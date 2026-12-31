// R4.2 theme/controls/containers/layout/input/reactive wiring tests.

///|
#warnings("-pub_struct_all_private")
struct R4TestMeasure {
  char_w : Double
  line_h : Double
}

///|
pub impl @c.Measure for R4TestMeasure with fn measure(
  self,
  text,
  _font_size,
  _max_width,
) -> @c.TextLayout {
  let n = @c.r3_codepoint_count(text)
  {
    width: n.to_double() * self.char_w,
    height: self.line_h,
    baseline: self.line_h * 0.8,
    lines: 1,
  }
}

///|
fn r4_test_measure() -> R4TestMeasure {
  { char_w: 8.0, line_h: 18.0 }
}

///|
fn r4_find_text_color(ops : Array[@c.DrawOp], needle : String) -> UInt32? {
  for op in ops {
    match op {
      @c.DrawOp::Text(text, _rect, _size, color) =>
        if text == needle {
          return Some(color)
        }
      _ => ()
    }
  }
  None
}

///|
fn r4_has_fill(ops : Array[@c.DrawOp], color : UInt32) -> Bool {
  for op in ops {
    match op {
      @c.DrawOp::Fill(_rect, c) => if c == color {
        return true
      }
      _ => ()
    }
  }
  false
}

///|
test "r4 theme switch, repaint-only and relayout invalidation, rollback" {
  let m = r4_test_measure()
  let surface = match R4UiSurface::new(m, 480.0, 360.0, @theme.ThemeMode::Light) {
    Ok(s) => s
    Err(e) => fail("surface create failed: " + e)
  }
  defer surface.dispose()
  match surface.add_panel(1, @containers.ContainerKind::Column, 8.0, 8.0, 1) {
    Ok(_) => ()
    Err(e) => fail("add column panel failed: " + e)
  }
  match surface.add_panel(2, @containers.ContainerKind::Row, 8.0, 6.0, 1) {
    Ok(_) => ()
    Err(e) => fail("add row panel failed: " + e)
  }
  match surface.add_panel(3, @containers.ContainerKind::Grid, 4.0, 4.0, 2) {
    Ok(_) => ()
    Err(e) => fail("add grid panel failed: " + e)
  }
  match surface.add_label(2, 10, "Title") {
    Ok(_) => ()
    Err(e) => fail("add label failed: " + e)
  }
  match surface.add_button(2, 11, "Click me") {
    Ok(_) => ()
    Err(e) => fail("add button failed: " + e)
  }
  match surface.add_checkbox(2, 12, "Enabled", false) {
    Ok(_) => ()
    Err(e) => fail("add checkbox failed: " + e)
  }
  match surface.add_slider(3, 13, 0.0, 100.0, 1.0, 40.0) {
    Ok(_) => ()
    Err(e) => fail("add slider failed: " + e)
  }
  match surface.add_label(3, 14, "Grid label") {
    Ok(_) => ()
    Err(e) => fail("add second label failed: " + e)
  }
  let rep0 = match surface.layout(480.0, 360.0) {
    Ok(r) => r
    Err(e) => fail("layout failed: " + e)
  }
  if rep0.recomputed_nodes == 0 || rep0.total_nodes == 0 {
    fail("initial layout recomputed no nodes")
  }
  if surface.panel_layout_children(2).length() != 3 {
    fail("row panel layout children mismatch")
  }
  let b0 = match surface.widget_bounds(11) {
    Some(b) => b
    None => fail("button bounds missing")
  }
  if b0.w <= 0.0 || b0.h <= 0.0 || b0.x + b0.w > 480.001 {
    fail("button bounds invalid: \{b0.x},\{b0.y},\{b0.w},\{b0.h}")
  }
  if surface.panel_layout_children(3).length() != 0 {
    fail("grid panel uses container placement, layout leaf should not have children")
  }
  let ops_light = surface.draw()
  let label_color_light = match r4_find_text_color(ops_light, "Title") {
    Some(c) => c
    None => fail("label text op missing in light theme")
  }
  if label_color_light != 0xFF1F2937U {
    fail("unexpected light text color: \{label_color_light}")
  }
  // Parent style invalidation + dark theme switch: colors change only, so the
  // layout tree stays cached and only repaint is requested.
  surface.set_theme_mode(@theme.ThemeMode::Dark)
  let rep_dark = surface.refresh_theme()
  if rep_dark.invalidation != "repaint" || rep_dark.relayout_required {
    fail(
      "dark theme switch should be repaint-only, got \{rep_dark.invalidation} relayout=\{rep_dark.relayout_required}",
    )
  }
  if rep_dark.repainted_controls < 5 {
    fail("dark theme did not repaint all controls: \{rep_dark.repainted_controls}")
  }
  let ops_dark = surface.draw()
  let label_color_dark = match r4_find_text_color(ops_dark, "Title") {
    Some(c) => c
    None => fail("label text op missing in dark theme")
  }
  if label_color_dark == label_color_light {
    fail("dark theme did not change text color")
  }
  let rep_after = match surface.layout(480.0, 360.0) {
    Ok(r) => r
    Err(e) => fail("layout after dark failed: " + e)
  }
  if rep_after.recomputed_nodes != 0 {
    fail(
      "color-only theme change invalidated layout: recomputed=\{rep_after.recomputed_nodes}",
    )
  }
  // Color token change is repaint-only.
  surface.set_theme_token("color.text", @theme.TokenValue::Color(0xFF112233U))
  let rep_color = surface.refresh_theme()
  if rep_color.invalidation != "repaint" || rep_color.relayout_triggered {
    fail("token color change should be repaint-only")
  }
  let ops_token = surface.draw()
  match r4_find_text_color(ops_token, "Title") {
    Some(c) => if c != 0xFF112233U {
      fail("token color not applied in draw: \{c}")
    }
    None => fail("label missing after token change")
  }
  // Size-affecting token change requires relayout.
  surface.set_theme_token("font.size", @theme.TokenValue::Number(23.0))
  let rep_font = surface.refresh_theme()
  if rep_font.invalidation != "relayout" || !rep_font.relayout_required ||
    !rep_font.relayout_triggered {
    fail("font size change should require relayout")
  }
  let rep_relayout = match surface.layout(480.0, 360.0) {
    Ok(r) => r
    Err(e) => fail("relayout failed: " + e)
  }
  if rep_relayout.recomputed_nodes == 0 {
    fail("relayout after font change recomputed no nodes")
  }
  let b1 = match surface.widget_bounds(11) {
    Some(b) => b
    None => fail("button bounds missing after relayout")
  }
  if b1.h <= b0.h {
    fail("button height did not grow with font: \{b0.h} -> \{b1.h}")
  }
  // Resize drives relayout and updates panel width/height report.
  let rep_resize = match surface.layout(640.0, 420.0) {
    Ok(r) => r
    Err(e) => fail("resize layout failed: " + e)
  }
  if rep_resize.width != 640.0 || rep_resize.height != 420.0 ||
    rep_resize.total_nodes == 0 {
    fail("resize layout report wrong")
  }
  if surface.relayout_count() == 0 || surface.repaint_count() == 0 {
    fail("invalidation counters not maintained")
  }
  // Invalid tree update rolls back and leaves existing children intact.
  let before_children = surface.panel_layout_children(2)
  match
    surface.set_panel_children_checked(2, [@c.NodeId::{ value: 99999 }]) {
    Err(_) => ()
    Ok(_) => fail("invalid layout node accepted")
  }
  let after_children = surface.panel_layout_children(2)
  if before_children.length() != after_children.length() {
    fail("children changed after rejected batch update")
  }
}

///|
test "r4 focus keyboard pointer capture, callback reentrancy and node removal" {
  let m = r4_test_measure()
  let surface = match R4UiSurface::new(m, 480.0, 360.0, @theme.ThemeMode::Light) {
    Ok(s) => s
    Err(e) => fail("surface create failed: " + e)
  }
  defer surface.dispose()
  match surface.add_panel(1, @containers.ContainerKind::Column, 8.0, 8.0, 1) {
    Ok(_) => ()
    Err(e) => fail("panel failed: " + e)
  }
  match surface.add_button(1, 21, "OK") {
    Ok(_) => ()
    Err(e) => fail("button failed: " + e)
  }
  match surface.add_checkbox(1, 22, "Check", false) {
    Ok(_) => ()
    Err(e) => fail("checkbox failed: " + e)
  }
  match surface.add_slider(1, 23, 0.0, 100.0, 1.0, 10.0) {
    Ok(_) => ()
    Err(e) => fail("slider failed: " + e)
  }
  match surface.layout(480.0, 360.0) {
    Ok(_) => ()
    Err(e) => fail("layout failed: " + e)
  }
  // Keyboard focus navigation via dispatcher focus.
  let f1 = surface.focus_next(1_000L)
  if f1 != 21 || !surface.control_focused(21) {
    fail("first focus should be button 21, got \{f1}")
  }
  let f2 = surface.focus_next(2_000L)
  if f2 != 22 || !surface.control_focused(22) || surface.control_focused(21) {
    fail("second focus should move to checkbox 22, got \{f2}")
  }
  match surface.key_down(13, 3_000L) {
    Ok(action) => if action != "toggle:on" {
      fail("unexpected checkbox key action: \{action}")
    }
    Err(e) => fail("key down failed: " + e)
  }
  if !surface.checked() || surface.last_action() != "toggle:on" {
    fail("checkbox key toggle failed: \{surface.last_action()}")
  }
  // Focused button activation increments click count.
  let _ = surface.focus_next(4_000L)
  // cycle back to first (21)
  let f3 = surface.focus_next(4_100L)
  if f3 != 21 {
    // focus order starts at focused 22 -> next is 23; jump again to 21.
    let f4 = surface.focus_next(4_200L)
    if f4 != 21 {
      fail("focus order did not wrap to button: \{f3}, \{f4}")
    }
  }
  match surface.key_down(13, 4_300L) {
    Ok(action) => if action != "activate:21" {
      fail("unexpected button key action: \{action}")
    }
    Err(e) => fail("button key failed: " + e)
  }
  if surface.click_count() != 1 {
    fail("click count not incremented: \{surface.click_count()}")
  }
  // Slider drag uses pointer capture; value updates on move.
  let slider_b = match surface.widget_bounds(23) {
    Some(b) => b
    None => fail("slider bounds missing")
  }
  let sx = slider_b.x + slider_b.w * 0.2
  let sy = slider_b.y + slider_b.h * 0.5
  match surface.pointer_down(sx, sy, 5_000L) {
    Ok(_) => ()
    Err(e) => fail("slider pointer down failed: " + e)
  }
  if surface.captured_id() != 23 {
    fail("slider did not capture pointer: \{surface.captured_id()}")
  }
  match surface.pointer_move(slider_b.x + slider_b.w * 0.8, sy, 5_100L) {
    Ok(action) => if !action.has_prefix("slider:") {
      fail("slider move action missing: \{action}")
    }
    Err(e) => fail("slider move failed: " + e)
  }
  if surface.slider_value() <= 10 {
    fail("slider value did not advance: \{surface.slider_value()}")
  }
  match surface.pointer_up(slider_b.x + slider_b.w * 0.8, sy, 5_200L) {
    Ok(_) => ()
    Err(e) => fail("slider pointer up failed: " + e)
  }
  if surface.captured_id() != 0 {
    fail("pointer capture not released")
  }
  // Callback reentrancy: action callback removes the checkbox control.
  let surface_ref = surface
  surface.set_action_callback(
    Some(fn(action : String) -> Unit {
      if action.has_prefix("activate:21") {
        ignore(surface_ref.remove_control(22))
      }
    }),
  )
  let button_b = match surface.widget_bounds(21) {
    Some(b) => b
    None => fail("button bounds missing")
  }
  match surface.pointer_down(button_b.x + 4.0, button_b.y + 4.0, 6_000L) {
    Ok(_) => ()
    Err(e) => fail("button pointer down failed: " + e)
  }
  match surface.pointer_up(button_b.x + 4.0, button_b.y + 4.0, 6_100L) {
    Ok(action) => if action != "activate:21" {
      fail("button click action mismatch: \{action}")
    }
    Err(e) => fail("button pointer up failed: " + e)
  }
  if surface.callback_fire_count() == 0 || surface.click_count() != 2 {
    fail("action callback did not run or click mismatch")
  }
  if surface.widget_bounds(22) is Some(_) {
    fail("checkbox still present after callback removal")
  }
  // Removing the focused node clears focus and further clicks miss it.
  if !surface.remove_control(21) {
    fail("remove button failed")
  }
  if surface.widget_bounds(21) is Some(_) || surface.focus_id() == 21 {
    fail("removed control still reachable")
  }
  match surface.pointer_down(button_b.x + 4.0, button_b.y + 4.0, 6_200L) {
    Ok(action) => if action != "" {
      fail("removed control still handled input")
    }
    Err(_) => ()
  }
}
