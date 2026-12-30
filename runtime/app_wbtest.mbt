// End-to-end runtime tests: metrics aggregation, hidden-window render loop,
// click/scroll/rebuild/resize/close flow and explicit WARP path.

///|
fn app_approx(a : Double, b : Double, tol : Double) -> Bool {
  let d = a - b
  (if d < 0.0 { -d } else { d }) <= tol
}

///|
fn app_pixel_close(
  actual : UInt32,
  expected : UInt32,
  tol : Int32,
  context : String,
) -> Unit raise {
  for shift in [24, 16, 8, 0] {
    let a = ((actual >> shift) & 0xFFU).reinterpret_as_int()
    let b = ((expected >> shift) & 0xFFU).reinterpret_as_int()
    let diff = if a >= b { a - b } else { b - a }
    if diff > tol {
      fail(
        "\{context}: expected 0x\{expected.to_string(radix=16)} got 0x\{actual.to_string(radix=16)} (shift \{shift} diff \{diff})",
      )
    }
  }
}

///|
fn app_rect_center(rect : @c.Rect) -> (Double, Double) {
  (rect.x + rect.w / 2.0, rect.y + rect.h / 2.0)
}

///|
fn runtime_must(
  res : Result[DesktopRuntime, String],
  context : String,
) -> DesktopRuntime raise {
  match res {
    Ok(r) => r
    Err(e) => fail("\{context}: \{e}")
  }
}

///|
test "runtime metrics aggregates render stats and phase timings" {
  let metrics = RuntimeMetrics::new(1000L)
  let s1 : @c.RenderStats = {
    seq: 1L,
    layout_us: 500L,
    paint_us: 800L,
    present_us: 900L,
  }
  let s2 : @c.RenderStats = {
    seq: 2L,
    layout_us: 2000L,
    paint_us: 1500L,
    present_us: 300L,
  }
  metrics.record_frame(s1, 1000L)
  metrics.record_frame(s2, 2000L)
  metrics.record_input_us(100L)
  metrics.record_scene_build_us(400L)
  metrics.record_submit_us(50L)
  metrics.record_queue(2L, 2L, 0L, 0L, 512)
  if metrics.sample_count() != 2 || metrics.frame_count() != 2 {
    fail("metrics sample counts mismatch")
  }
  if metrics.input_sample_count() != 1 || metrics.submit_sample_count() != 1 ||
    metrics.build_sample_count() != 1 {
    fail("metrics phase sample counts mismatch")
  }
  let json = metrics.to_json()
  for needle in [
    "cairn-ui.runtime_metrics.v1",
    "\"sample_count\":2",
    "\"frame_count\":2",
    "\"input_phase\"",
    "\"scene_build_phase\"",
    "\"submit_phase\"",
    "\"queue\"",
    "\"checksum_mismatches\":0",
  ] {
    if !json.contains(needle) {
      fail("metrics JSON missing '\{needle}': " + json)
    }
  }
  if json.contains("\"fps\"") || json.contains("\"frame_rate\"") {
    fail("metrics JSON must not expose derived FPS fields")
  }
  // Over-budget sample is reflected by the frame_stats summary.
  if !json.contains("over_budget") {
    fail("metrics JSON lacks over_budget statistics")
  }
  let series = metrics.frame_series_json()
  if !series.contains("cairn-ui.frame_timeseries.v1") {
    fail("frame series JSON schema missing")
  }
  if series.contains("\"fps\"") || series.contains("\"frame_rate\"") {
    fail("frame series JSON must not expose derived FPS fields")
  }
  metrics.reset()
  if metrics.sample_count() != 0 || metrics.frame_count() != 0 {
    fail("metrics reset did not clear samples")
  }
}

///|
test "desktop runtime hidden window end-to-end render, input, rebuild, resize" {
  let rt = runtime_must(
    DesktopRuntime::create(
      false,
      "Cairn runtime end-to-end test",
      520.0,
      420.0,
      false,
    ),
    "runtime create",
  )
  let info = rt.device_info()
  if info.owns_window {
    fail("runtime must borrow the window HWND")
  }
  if info.format != @dxgi_device.DXGI_FORMAT_B8G8R8A8_UNORM {
    fail("unexpected swapchain format")
  }
  if rt.is_warp() {
    fail("expected hardware device on this machine")
  }
  if rt.window_hwnd() == 0UL {
    fail("runtime window has null HWND")
  }
  match rt.render_if_needed(1_000_000L, 0) {
    Err(e) => fail("first render failed: " + e)
    Ok(rendered) =>
      if !rendered {
        fail("dirty initial scene did not render")
      }
  }
  if rt.metrics_sample_count() != 1 || rt.frames_rendered() != 1L {
    fail("first frame was not recorded")
  }
  let b = match rt.button_bounds() {
    Some(r) => r
    None => fail("button bounds missing after render")
  }
  let edge_x = b.x + b.w - 4.0
  let edge_y = b.y + b.h / 2.0
  let initial_pixel = match rt.read_offscreen_pixel_at_dip(edge_x, edge_y) {
    Ok(p) => p
    Err(e) => fail("offscreen pixel read failed: " + e)
  }
  app_pixel_close(initial_pixel, 0xFF3366CCU, 2, "initial button fill")
  let (bx, by) = app_rect_center(b)
  match rt.inject_click_at(bx, by, 1_100_000L) {
    Err(e) => fail("inject click failed: " + e)
    Ok(report) =>
      if report.target != rt.button_id() {
        fail("click did not target button")
      }
  }
  if rt.click_count() != 1 || rt.button_color() != 0xFFCC6633U {
    fail("reactive click state did not update")
  }
  if rt.focus_id() != rt.button_id() {
    fail("click focus did not move to button")
  }
  if rt.button_label_text() != "Clicks: 1" {
    fail("computed label did not update in runtime")
  }
  @task_queue.sleep_us(30_000L)
  match rt.render_if_needed(1_150_000L, 0) {
    Err(e) => fail("second render failed: " + e)
    Ok(rendered) =>
      if !rendered {
        fail("post-click scene should render")
      }
  }
  let clicked_pixel = match rt.read_offscreen_pixel_at_dip(edge_x, edge_y) {
    Ok(p) => p
    Err(e) => fail("post-click pixel read failed: " + e)
  }
  app_pixel_close(clicked_pixel, 0xFFCC6633U, 2, "toggled button fill")
  if rt.queue_submitted_count() < 2L {
    fail("frame payloads were not submitted to the task queue")
  }
  if rt.queue_checksum_mismatches() != 0L {
    fail("queued frame payload checksum mismatches occurred")
  }
  if rt.queue_completed_count() < 1L {
    fail("no queued frame completion was observed")
  }
  // Scroll reuses the unchanged layout and keeps clipping/offset rendering.
  let viewport = match rt.viewport_bounds() {
    Some(r) => r
    None => fail("viewport bounds missing")
  }
  if rt.max_scroll() <= 0.0 {
    fail("runtime scene has no scrollable content")
  }
  let (vx, vy) = app_rect_center(viewport)
  match rt.inject_wheel_at(vx, vy, -3.0, 1_200_000L) {
    Err(e) => fail("inject wheel failed: " + e)
    Ok(_) => ()
  }
  if !app_approx(rt.scroll_y(), 144.0, 0.001) {
    fail("runtime scroll_y mismatch: \{rt.scroll_y()}")
  }
  match rt.render_if_needed(1_250_000L, 0) {
    Err(e) => fail("scroll render failed: " + e)
    Ok(rendered) =>
      if !rendered {
        fail("scroll did not dirty the scene")
      }
  }
  let scroll_stats = rt.last_layout_stats()
  if scroll_stats.recomputed_nodes != 0 ||
    scroll_stats.reused_nodes != scroll_stats.total_nodes {
    fail(
      "runtime scroll invalidated layout: recomputed=\{scroll_stats.recomputed_nodes} total=\{scroll_stats.total_nodes}",
    )
  }
  // Controlled device rebuild keeps the UI state and renders again.
  let rebuilt_info = match rt.simulate_device_loss_and_rebuild() {
    Err(e) => fail("controlled rebuild failed: " + e)
    Ok(i) => i
  }
  if rt.recovery_count() != 1 || rebuilt_info.recovery_count != 1 {
    fail("runtime recovery count did not increment")
  }
  match rt.render_if_needed(1_300_000L, 0) {
    Err(e) => fail("post-rebuild render failed: " + e)
    Ok(rendered) =>
      if !rendered {
        fail("scene was not marked dirty after rebuild")
      }
  }
  let rebuilt_pixel = match rt.read_offscreen_pixel_at_dip(edge_x, edge_y) {
    Ok(p) => p
    Err(e) => fail("post-rebuild pixel read failed: " + e)
  }
  app_pixel_close(rebuilt_pixel, 0xFFCC6633U, 2, "post-rebuild button fill")
  // Window resize resizes swapchain and renderer, then redraws.
  let old_w = rt.window_width_px()
  match rt.resize_window(460.0, 380.0) {
    Err(e) => fail("resize_window failed: " + e)
    Ok(_) => ()
  }
  match rt.pump_and_dispatch(1_350_000L) {
    Err(e) => fail("pump after resize failed: " + e)
    Ok(_) => ()
  }
  match rt.render_if_needed(1_400_000L, 0) {
    Err(e) => fail("post-resize render failed: " + e)
    Ok(rendered) =>
      if !rendered {
        fail("resize did not dirty the scene")
      }
  }
  if rt.window_width_px() == old_w {
    fail("window width did not change after resize")
  }
  let new_button = match rt.button_bounds() {
    Some(r) => r
    None => fail("button bounds missing after resize")
  }
  let resized_pixel = match
    rt.read_offscreen_pixel_at_dip(
      new_button.x + new_button.w - 4.0,
      new_button.y + new_button.h / 2.0,
    ) {
    Ok(p) => p
    Err(e) => fail("post-resize pixel read failed: " + e)
  }
  app_pixel_close(resized_pixel, 0xFFCC6633U, 2, "post-resize button fill")
  if rt.metrics_sample_count() < 4 {
    fail("runtime metrics did not record all rendered frames")
  }
  let metrics_json = rt.metrics_json()
  for needle in [
    "cairn-ui.runtime_metrics.v1",
    "\"input_phase\"",
    "\"scene_build_phase\"",
    "\"submit_phase\"",
    "\"checksum_mismatches\":0",
  ] {
    if !metrics_json.contains(needle) {
      fail("runtime metrics JSON missing '\{needle}'")
    }
  }
  if metrics_json.contains("\"fps\"") || metrics_json.contains("\"frame_rate\"") {
    fail("runtime metrics JSON exposed derived FPS fields")
  }
  let frames_json = rt.frame_series_json()
  if !frames_json.contains("cairn-ui.frame_timeseries.v1") {
    fail("runtime frame series schema missing")
  }
  rt.close()
  if !rt.is_closed() || !rt.should_close() {
    fail("runtime did not close cleanly")
  }
  match rt.render_if_needed(2_000_000L, 0) {
    Ok(rendered) =>
      if rendered {
        fail("closed runtime rendered a frame")
      }
    Err(_) => ()
  }
  rt.close()
}

///|
test "desktop runtime explicit WARP path renders scene" {
  let rt = runtime_must(
    DesktopRuntime::create(
      false,
      "Cairn runtime WARP end-to-end test",
      240.0,
      200.0,
      true,
    ),
    "WARP runtime create",
  )
  if !rt.is_warp() {
    fail("explicit WARP runtime did not select WARP")
  }
  let mut has_explicit = false
  for reason in rt.device_info().fallback_reasons {
    if reason.to_string().contains("explicit_warp_requested") {
      has_explicit = true
    }
  }
  if !has_explicit {
    fail("WARP fallback reason explicit_warp_requested missing")
  }
  match rt.render_if_needed(3_000_000L, 0) {
    Err(e) => fail("WARP render failed: " + e)
    Ok(rendered) =>
      if !rendered {
        fail("WARP runtime initial scene did not render")
      }
  }
  let b = match rt.button_bounds() {
    Some(r) => r
    None => fail("WARP button bounds missing")
  }
  let px = match rt.read_offscreen_pixel_at_dip(b.x + b.w - 4.0, b.y + b.h / 2.0) {
    Ok(p) => p
    Err(e) => fail("WARP pixel read failed: " + e)
  }
  app_pixel_close(px, 0xFF3366CCU, 2, "WARP button fill")
  rt.close()
}
