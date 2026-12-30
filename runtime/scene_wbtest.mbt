// Headless interaction tests for the runtime scene: reactive state, layout
// reuse, input routing/focus, clipping/scroll, keyed removal, animation and
// snapshot immutability. No GPU or OS window is required here.

///|
pub struct TestMeasure {
  dummy : Int32
}

///|
pub impl @c.Measure for TestMeasure with fn measure(_, text, size, limit) {
  let width = text.length().to_double() * size * 0.55
  let w = if limit > 0.0 && width > limit { limit } else { width }
  { width: w, height: size * 1.25, baseline: size, lines: 1, }
}

///|
fn scene_fixture() -> Scene {
  let tm : TestMeasure = { dummy: 0 }
  let measure : &@c.Measure = tm
  Scene::new(measure, 560.0, 420.0)
}

///|
fn event(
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
fn center(rect : @c.Rect) -> (Double, Double) {
  (rect.x + rect.w / 2.0, rect.y + rect.h / 2.0)
}

///|
fn expect_snapshot_ok(
  scene : Scene,
  seq : Int64,
  scale : Double,
) -> @c.FrameSnapshot raise {
  match scene.build_snapshot(seq, scale) {
    Ok(s) => s
    Err(e) => fail("build_snapshot failed: " + e)
  }
}

///|
fn contains_fill_color(frame : @c.FrameSnapshot, color : UInt32) -> Bool {
  for op in frame.commands.items {
    match op {
      @c.DrawOp::Fill(_, c) => if c == color { return true }
      _ => ()
    }
  }
  false
}

///|
fn count_ops(frame : @c.FrameSnapshot) -> Int32 {
  frame.commands.items.length()
}

///|
fn snapshot_valid(frame : @c.FrameSnapshot) -> Bool {
  match @display_list.validate(frame.commands) {
    Ok(_) => true
    Err(_) => false
  }
}

///|
fn approx(a : Double, b : Double, tol : Double) -> Bool {
  let d = a - b
  (if d < 0.0 { -d } else { d }) <= tol
}

///|
test "scene click toggles reactive color and layout reuse" {
  let scene = scene_fixture()
  let frame1 = expect_snapshot_ok(scene, 1L, 1.0)
  if !snapshot_valid(frame1) || count_ops(frame1) < 10 {
    fail("initial snapshot is invalid or too small")
  }
  if !contains_fill_color(frame1, 0xFF3366CCU) {
    fail("initial button color fill missing")
  }
  let bounds = match scene.button_bounds() {
    Some(b) => b
    None => fail("button bounds missing after layout")
  }
  let (bx, by) = center(bounds)
  let report = scene.dispatch_event(
    event(@c.EventKind::Down, bx, by, 0.0, 0, 100L),
    100L,
  )
  if report.target != scene.button_id() {
    fail("click did not target the button node")
  }
  if scene.click_count() != 1 {
    fail("click count did not update through reactive state")
  }
  if scene.button_color() != 0xFFCC6633U {
    fail("button color signal did not toggle")
  }
  if scene.focus_id() != scene.button_id() {
    fail("click did not move focus to the button")
  }
  if scene.button_label_text() != "Clicks: 1" {
    fail("computed button label did not refresh")
  }
  let frame2 = expect_snapshot_ok(scene, 2L, 1.0)
  if !snapshot_valid(frame2) {
    fail("post-click snapshot invalid")
  }
  if !contains_fill_color(frame2, 0xFFCC6633U) {
    fail("post-click button color not in display list")
  }
  // Same inputs without state changes must reuse the whole layout.
  let frame3 = expect_snapshot_ok(scene, 3L, 1.0)
  let stats = scene.last_layout_stats()
  if stats.recomputed_nodes != 0 || stats.reused_nodes != stats.total_nodes {
    fail(
      "unchanged layout was not reused: recomputed=\{stats.recomputed_nodes} reused=\{stats.reused_nodes} total=\{stats.total_nodes}",
    )
  }
  if frame3.seq != 3L || !snapshot_valid(frame3) {
    fail("third snapshot metadata invalid")
  }
  scene.dispose()
}

///|
test "scene wheel scroll reuses layout and keeps clip/offset snapshot" {
  let scene = scene_fixture()
  let frame1 = expect_snapshot_ok(scene, 1L, 1.0)
  let viewport = match scene.viewport_bounds() {
    Some(b) => b
    None => fail("viewport bounds missing")
  }
  if scene.max_scroll() <= 0.0 {
    fail("scroll content should exceed viewport height")
  }
  let (vx, vy) = center(viewport)
  ignore(
    scene.dispatch_event(
      event(@c.EventKind::Wheel, vx, vy, -3.0, 0, 200L),
      200L,
    ),
  )
  if !approx(scene.scroll_y(), 144.0, 0.001) {
    fail("wheel delta did not update scroll_y: \{scene.scroll_y()}")
  }
  if scene.scroll_event_count() != 1 {
    fail("scroll listener was not invoked once")
  }
  let frame2 = expect_snapshot_ok(scene, 2L, 1.0)
  let stats = scene.last_layout_stats()
  if stats.recomputed_nodes != 0 || stats.reused_nodes != stats.total_nodes {
    fail(
      "wheel scroll invalidated layout: recomputed=\{stats.recomputed_nodes} total=\{stats.total_nodes}",
    )
  }
  let mut has_clip = false
  let mut has_offset = false
  for op in frame2.commands.items {
    match op {
      @c.DrawOp::PushClip(_) => has_clip = true
      @c.DrawOp::PushOffset(_, oy) =>
        if approx(oy, -144.0, 0.001) {
          has_offset = true
        }
      _ => ()
    }
  }
  if !has_clip || !has_offset {
    fail("scroll snapshot lacks viewport clip or negative offset")
  }
  if !snapshot_valid(frame2) {
    fail("scroll snapshot stacks are unbalanced")
  }
  let mut row0_visible = false
  let mut later_row_visible = false
  for op in frame2.commands.items {
    match op {
      @c.DrawOp::Text(t, _, _, _) => {
        if t == "Row 0" {
          row0_visible = true
        }
        if t == "Row 5" || t == "Row 8" {
          later_row_visible = true
        }
      }
      _ => ()
    }
  }
  if row0_visible {
    fail("scrolled-out row 0 was still drawn")
  }
  if !later_row_visible {
    fail("scrolled-in rows were not found by spatial query")
  }
  if count_ops(frame2) >= count_ops(frame1) + 4 {
    fail("spatial culling did not reduce visible row operations")
  }
  // Clamp at both ends.
  ignore(
    scene.dispatch_event(
      event(@c.EventKind::Wheel, vx, vy, -1000.0, 0, 210L),
      210L,
    ),
  )
  if !approx(scene.scroll_y(), scene.max_scroll(), 0.001) {
    fail("scroll did not clamp to max_scroll")
  }
  ignore(
    scene.dispatch_event(
      event(@c.EventKind::Wheel, vx, vy, 1000.0, 0, 220L),
      220L,
    ),
  )
  if !approx(scene.scroll_y(), 0.0, 0.001) {
    fail("scroll did not clamp to zero at top")
  }
  scene.dispose()
}

///|
test "scene focus, keyboard activation and keyed node removal" {
  let scene = scene_fixture()
  ignore(expect_snapshot_ok(scene, 1L, 1.0))
  let removable_id = scene.removable_id()
  let rb = match scene.removable_bounds() {
    Some(b) => b
    None => fail("removable bounds missing")
  }
  let (rx, ry) = center(rb)
  // Focus the button first to verify focus moves, then remove the focused
  // removable node and verify removal blurs it.
  let initial_bb = match scene.button_bounds() {
    Some(b) => b
    None => fail("initial button bounds missing")
  }
  let (ibx, iby) = center(initial_bb)
  ignore(
    scene.dispatch_event(
      event(@c.EventKind::Down, ibx, iby, 0.0, 0, 290L),
      290L,
    ),
  )
  if scene.focus_id() != scene.button_id() {
    fail("button focus not set before removal")
  }
  let rep = scene.dispatch_event(
    event(@c.EventKind::Down, rx, ry, 0.0, 0, 300L),
    300L,
  )
  if rep.target != removable_id {
    fail("click did not hit the removable node")
  }
  if scene.focus_id() != 0 {
    fail("removing the focused node did not blur it")
  }
  if !scene.is_removed() {
    fail("removable node was not removed after click")
  }
  if scene.tree_has_node(removable_id) {
    fail("removed node still present in component tree")
  }
  if scene.dispatcher_has_node(removable_id) {
    fail("removed node still registered in input dispatcher")
  }
  if scene.dispatcher_hit_test(rx, ry) == removable_id {
    fail("removed node still hit-testable")
  }
  let frame2 = expect_snapshot_ok(scene, 2L, 1.0)
  if !snapshot_valid(frame2) {
    fail("snapshot after removal invalid")
  }
  if contains_fill_color(frame2, 0xFFB45309U) {
    fail("removed node still drawn in display list")
  }
  if scene.tree_stats().released_total < 1 {
    fail("tree release statistics did not record removal")
  }
  // Focus the button by click, then activate it through keyboard focus routing.
  let bb = match scene.button_bounds() {
    Some(b) => b
    None => fail("button bounds missing after removal")
  }
  let (bx, by) = center(bb)
  ignore(scene.dispatch_event(event(@c.EventKind::Down, bx, by, 0.0, 0, 310L), 310L))
  if scene.focus_id() != scene.button_id() {
    fail("button focus not set")
  }
  let before = scene.click_count()
  let key_report = scene.dispatch_event(
    event(@c.EventKind::KeyDown, 0.0, 0.0, 0.0, 32, 320L),
    320L,
  )
  if key_report.target != scene.button_id() {
    fail("keyboard event did not route to focused button")
  }
  if scene.click_count() != before + 1 {
    fail("keyboard activation did not update reactive click count")
  }
  scene.dispose()
}

///|
test "scene animation samples monotonic time and goes idle" {
  let scene = scene_fixture()
  ignore(expect_snapshot_ok(scene, 1L, 1.0))
  if scene.has_active_animation() || scene.request_frame() {
    fail("new scene should be idle without animation")
  }
  let bb = match scene.button_bounds() {
    Some(b) => b
    None => fail("button bounds missing")
  }
  let (bx, by) = center(bb)
  ignore(
    scene.dispatch_event(
      event(@c.EventKind::Down, bx, by, 0.0, 0, 1_000_000L),
      1_000_000L,
    ),
  )
  if !scene.has_active_animation() {
    fail("click did not start animation timeline")
  }
  if !scene.request_frame() {
    fail("active timeline did not request a frame")
  }
  ignore(scene.sample_animation(1_200_000L))
  let mid = scene.animation_progress()
  if !(mid > 0.0 && mid < 1.0) {
    fail("animation midpoint progress out of range: \{mid}")
  }
  ignore(scene.sample_animation(1_600_000L))
  if !approx(scene.animation_progress(), 1.0, 0.000001) {
    fail("animation did not reach final value")
  }
  if scene.has_active_animation() {
    fail("completed animation still requests work")
  }
  if scene.request_frame() {
    fail("idle timeline still requested a frame")
  }
  let frame2 = expect_snapshot_ok(scene, 2L, 1.0)
  if !contains_fill_color(frame2, 0xFF5BD6A6U) {
    fail("animated progress bar fill missing at completion")
  }
  let update = match scene.last_update() {
    Some(u) => u
    None => fail("last animation update missing")
  }
  if update.completed.length() < 1 {
    fail("completion event missing from final animation sample")
  }
  scene.dispose()
}

///|
test "scene dpi scale and image resource produce valid snapshots" {
  let scene = scene_fixture()
  scene.set_image_resource(Some({ slot: 1, generation: 2, }))
  let frame = expect_snapshot_ok(scene, 7L, 2.0)
  if frame.scale != 2.0 || frame.seq != 7L {
    fail("snapshot scale/seq mismatch")
  }
  if !snapshot_valid(frame) {
    fail("scaled snapshot invalid")
  }
  let mut has_image = false
  for op in frame.commands.items {
    match op {
      @c.DrawOp::Image(id, _) =>
        if id.slot == 1 && id.generation == 2 {
          has_image = true
        }
      _ => ()
    }
  }
  if !has_image {
    fail("image draw op missing from snapshot")
  }
  scene.dispose()
}
