// R4.3 virtual list / scrolling / node pool / texture cache / redraw tests.

///|
fn r4_virtual_make(count : Int32) -> R4VirtualView raise {
  let view = match R4VirtualView::new(28.0, 4, 300.0, 120.0, 48.0) {
    Err(e) => fail("virtual view create failed: " + e)
    Ok(v) => v
  }
  view.set_count(count)
  for i in 0..<count {
    let h = 20.0 + (i % 5).to_double() * 6.0
    ignore(view.correct_row_height(i, h))
  }
  view
}

///|
test "r4 virtual reuse plan, scroll reuse, pixel parity and resource bounds" {
  if @spatial_index.damage_full_redraw_rect_threshold() != 4096 {
    fail("4096 damage threshold changed")
  }
  let view = r4_virtual_make(200)
  view.enable_pixel_parity(true)
  view.stop_animation()
  ignore(view.jump_to_offset(0.0))
  let first = match view.sync() {
    Err(e) => fail("initial sync failed: " + e)
    Ok(r) => r
  }
  if first.active_nodes <= 0 || first.active_nodes > 20 {
    fail("initial active node count out of range: \{first.active_nodes}")
  }
  if view.tree_live_nodes() != first.active_nodes + 1 ||
    view.spatial_len() != first.active_nodes {
    fail(
      "node pool/spatial index out of sync: tree=\{view.tree_live_nodes()} spatial=\{view.spatial_len()} active=\{first.active_nodes}",
    )
  }
  let live0 = first.active_nodes
  let created0 = view.created_total()
  // Idle second sync reuses every live node and creates nothing.
  let idle = match view.sync() {
    Err(e) => fail("idle sync failed: " + e)
    Ok(r) => r
  }
  if idle.created != 0 || idle.released != 0 || idle.reused != live0 {
    fail(
      "idle sync not pure reuse: created=\{idle.created} released=\{idle.released} reused=\{idle.reused}",
    )
  }
  if view.created_total() != created0 {
    fail("idle sync created nodes")
  }
  // 48 DIP default wheel step: -0.5 notches = +24 DIP.
  if view.wheel_step_dip() != 48.0 {
    fail("default wheel step is not 48 DIP")
  }
  let scroll = match view.wheel(-0.5, 10_000L) {
    Err(e) => fail("wheel failed: " + e)
    Ok(r) => r
  }
  if scroll.offset != 24.0 || scroll.consumed_dip != 24.0 {
    fail("wheel offset mismatch: \{scroll.offset} consumed=\{scroll.consumed_dip}")
  }
  let tex_before = view.texture_allocations()
  let rep = match view.sync() {
    Err(e) => fail("scroll sync failed: " + e)
    Ok(r) => r
  }
  if rep.redraw_full {
    fail("integer small scroll forced full redraw: " + rep.redraw_reason)
  }
  if rep.reused <= 0 {
    fail("scroll reused no nodes")
  }
  let (identical0, mismatches0) = view.last_pixel_diff()
  if !identical0 || mismatches0 != 0 {
    fail("incremental scroll differs from full redraw: mismatches=\{mismatches0}")
  }
  let full_area = 300.0 * 120.0
  if rep.repaint_area >= full_area {
    fail(
      "incremental repaint area not smaller than full: \{rep.repaint_area} full=\{rep.redraw_full} reason=\{rep.redraw_reason}",
    )
  }
  if view.incremental_redraws() == 0 {
    fail("incremental redraw counter not incremented")
  }
  // Textures for rows that were already live are reused (no new allocation
  // for reused rows); new exposed rows allocate at most a few textures.
  if view.texture_allocations() - tex_before > rep.created {
    fail("texture allocations exceed created row count")
  }
  if view.texture_live() != view.active_node_count() {
    fail(
      "live texture count does not match active rows: \{view.texture_live()} vs \{view.active_node_count()}",
    )
  }
  // 24 DIP legacy fallback config still works.
  let legacy = match R4VirtualView::new(24.0, 3, 240.0, 100.0, 24.0) {
    Err(e) => fail("legacy view create failed: " + e)
    Ok(v) => v
  }
  legacy.set_count(20)
  ignore(legacy.wheel(-1.0, 1_000L))
  if legacy.scroll_offset() != 24.0 {
    fail("legacy 24 DIP wheel step mismatch: \{legacy.scroll_offset()}")
  }
  // 4096 damage rectangles fall back to full redraw with recorded reason.
  view.inject_extra_damage_for_test(4096)
  let huge = match view.sync() {
    Err(e) => fail("huge damage sync failed: " + e)
    Ok(r) => r
  }
  if !huge.redraw_full || huge.redraw_reason != "damage_threshold_4096" {
    fail(
      "4096 damage threshold did not force full redraw: full=\{huge.redraw_full} reason=\{huge.redraw_reason}",
    )
  }
}

///|
test "r4 virtual rapid reversal, jump, inertia, boundary residual and height anchor" {
  let view = r4_virtual_make(300)
  view.enable_pixel_parity(true)
  ignore(view.jump_to_key(150, false))
  let start = match view.sync() {
    Err(e) => fail("jump sync failed: " + e)
    Ok(r) => r
  }
  if start.anchor_key <= 0L || start.anchor_key > 150L {
    fail("jump anchor key out of range: \{start.anchor_key}")
  }
  // Rapid reversal: alternate direction and verify bounded pool + parity.
  let mut now = 100_000L
  for i in 0..<40 {
    let delta = if i % 2 == 0 { -0.5 } else { 0.5 }
    now = now + 16_000L
    ignore(view.wheel(delta, now))
    let r = match view.sync() {
      Err(e) => fail("reversal sync failed: " + e)
      Ok(v) => v
    }
    if r.active_nodes > 24 {
      fail("active nodes grew during reversal: \{r.active_nodes}")
    }
    if view.tree_live_nodes() != r.active_nodes + 1 ||
      view.spatial_len() != r.active_nodes {
      fail("pool mismatch during reversal")
    }
    if view.texture_live() > r.active_nodes {
      fail("texture live exceeds active rows during reversal: \{view.texture_live()} > \{r.active_nodes}")
    }
    let (ident, mm) = view.last_pixel_diff()
    if !ident {
      fail("rapid reversal pixel mismatch: \{mm}")
    }
  }
  // Jump to end clamps to max; further downward wheel has residual for parent.
  ignore(view.jump_to_end())
  let end_sync = match view.sync() {
    Err(e) => fail("end sync failed: " + e)
    Ok(r) => r
  }
  if end_sync.scroll_offset <= 0.0 {
    fail("jump to end produced zero offset")
  }
  let boundary = match view.wheel(-1.0, now + 16_000L) {
    Err(e) => fail("boundary wheel failed: " + e)
    Ok(r) => r
  }
  if boundary.residual_dip <= 0.0 || boundary.consumed_dip != 0.0 {
    fail(
      "boundary did not pass residual to parent: consumed=\{boundary.consumed_dip} residual=\{boundary.residual_dip}",
    )
  }
  // Smooth + inertia animation advances over ticks and settles.
  ignore(view.jump_to_offset(500.0))
  match view.set_smooth_inertia(true, true, 6.0) {
    Ok(_) => ()
    Err(e) => fail("set smooth/inertia failed: " + e)
  }
  let t0 = now + 100_000L
  let w = match view.wheel(-1.0, t0) {
    Err(e) => fail("smooth wheel failed: " + e)
    Ok(r) => r
  }
  if !w.needs_next_frame {
    fail("smooth wheel did not request next frame")
  }
  let mut tick_now = t0
  let mut moved = false
  for _ in 0..<200 {
    tick_now = tick_now + 16_000L
    let needs = match view.tick(tick_now) {
      Err(e) => fail("tick failed: " + e)
      Ok(v) => v
    }
    if view.scroll_offset() != 500.0 {
      moved = true
    }
    if !needs {
      break
    }
  }
  if !moved {
    fail("smooth/inertia scroll never moved")
  }
  let needs_after = match view.tick(tick_now + 16_000L) {
    Err(e) => fail("settle tick failed: " + e)
    Ok(v) => v
  }
  if needs_after {
    fail("smooth/inertia animation did not settle")
  }
  // Height correction above the anchored row keeps that row's viewport y.
  match view.set_smooth_inertia(false, false, 6.0) {
    Ok(_) => ()
    Err(e) => fail("disable smooth failed: " + e)
  }
  ignore(view.jump_to_key(150, false))
  let anchor_rep = match view.sync() {
    Err(e) => fail("anchor sync failed: " + e)
    Ok(r) => r
  }
  let anchor_key = anchor_rep.anchor_key
  let anchor_rect0 = match view.row_rect(anchor_key) {
    Some(r) => r
    None => fail("anchor row rect missing")
  }
  let offset0 = view.scroll_offset()
  let anchor_index = anchor_key.to_int() - 1
  let new_off = match view.correct_row_height((anchor_index - 1).max(0), 60.0) {
    Err(e) => fail("correct_row_height failed: " + e)
    Ok(v) => v
  }
  if new_off <= offset0 {
    fail("anchor offset did not increase after height growth above anchor: \{offset0} -> \{new_off}")
  }
  let after = match view.sync() {
    Err(e) => fail("post-correction sync failed: " + e)
    Ok(_) => ()
  }
  let _ = after
  let anchor_rect1 = match view.row_rect(anchor_key) {
    Some(r) => r
    None => fail("anchor row rect missing after correction")
  }
  if (anchor_rect1.y - anchor_rect0.y).abs() > 0.001 {
    fail(
      "anchor row moved after height correction: \{anchor_rect0.y} -> \{anchor_rect1.y}",
    )
  }
}

///|
test "r4 virtual cache invalidation on viewport, dpi and device generation" {
  let view = r4_virtual_make(120)
  ignore(view.jump_to_offset(200.0))
  ignore(view.sync())
  let key = match view.sync() {
    Ok(r) => r.anchor_key
    Err(e) => fail("sync failed: " + e)
  }
  let before = match view.row_texture_of(key) {
    Some(t) => t
    None => fail("row texture missing")
  }
  let inv0 = view.texture_invalidations()
  match view.set_viewport(400.0, 160.0) {
    Ok(_) => ()
    Err(e) => fail("set_viewport failed: " + e)
  }
  let r1 = match view.sync() {
    Err(e) => fail("resize sync failed: " + e)
    Ok(r) => r
  }
  if !r1.redraw_full || r1.redraw_reason != "viewport_resize" {
    fail("viewport resize did not force full redraw: " + r1.redraw_reason)
  }
  if view.texture_invalidations() <= inv0 {
    fail("texture invalidations not counted")
  }
  let after_resize = match view.row_texture_of(key) {
    Some(t) => t
    None => fail("row texture missing after resize")
  }
  if after_resize.0 == before.0 && after_resize.1 == before.1 {
    fail(
      "texture slot/generation not bumped on resize: before=(\{before.0},\{before.1}) after=(\{after_resize.0},\{after_resize.1})",
    )
  }
  match view.set_dpi(144) {
    Ok(_) => ()
    Err(e) => fail("set_dpi failed: " + e)
  }
  let r2 = match view.sync() {
    Err(e) => fail("dpi sync failed: " + e)
    Ok(r) => r
  }
  if !r2.redraw_full || r2.redraw_reason != "dpi_change" {
    fail("dpi change did not force full redraw: " + r2.redraw_reason)
  }
  let after_dpi = match view.row_texture_of(key) {
    Some(t) => t
    None => fail("row texture missing after dpi change")
  }
  if after_dpi.0 == after_resize.0 && after_dpi.1 == after_resize.1 {
    fail("texture generation not bumped on dpi change")
  }
  view.note_device_generation(2)
  let r3 = match view.sync() {
    Err(e) => fail("device gen sync failed: " + e)
    Ok(r) => r
  }
  if !r3.redraw_full || r3.redraw_reason != "device_generation" {
    fail("device generation change did not force full redraw: " + r3.redraw_reason)
  }
  let after_gen = match view.row_texture_of(key) {
    Some(t) => t
    None => fail("row texture missing after device generation")
  }
  if after_gen.0 == after_dpi.0 && after_gen.1 == after_dpi.1 {
    fail("texture generation not bumped on device generation change")
  }
  // Steady scrolling after recovery stays bounded in nodes, textures, spatial
  // index and widget tree (no resource growth).
  let mut offset = 200.0
  for i in 0..<200 {
    offset = (offset + (if i % 7 == 0 { -31.0 } else { 17.0 })).max(0.0)
    ignore(view.jump_to_offset(offset))
    let r = match view.sync() {
      Err(e) => fail("steady sync failed: " + e)
      Ok(v) => v
    }
    if r.active_nodes > 26 {
      fail("active nodes grew: \{r.active_nodes}")
    }
    if view.tree_live_nodes() != r.active_nodes + 1 ||
      view.spatial_len() != r.active_nodes {
      fail("pool/spatial growth mismatch")
    }
    if view.texture_live() != r.active_nodes {
      fail("texture live mismatch: \{view.texture_live()} vs \{r.active_nodes}")
    }
    if view.created_total() - view.released_total() != r.active_nodes {
      fail(
        "created/released conservation broken: created=\{view.created_total()} released=\{view.released_total()} active=\{r.active_nodes}",
      )
    }
  }
}
