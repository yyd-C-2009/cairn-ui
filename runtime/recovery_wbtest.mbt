// R2.1 device-loss recovery tests: controlled faults injected at normal step
// and resize call sites, hardware and WARP separately. Real driver faults are
// not forced (listed as untested in docs/R2.1.md).

///|
fn rec_pixel_close(actual : UInt32, expected : UInt32, context : String) -> Unit raise {
  for shift in [24, 16, 8, 0] {
    let a = ((actual >> shift) & 0xFFU).reinterpret_as_int()
    let b = ((expected >> shift) & 0xFFU).reinterpret_as_int()
    let diff = if a >= b { a - b } else { b - a }
    if diff > 3 {
      fail(
        "\{context}: expected 0x\{expected.to_string(radix=16)} got 0x\{actual.to_string(radix=16)}",
      )
    }
  }
}

///|
fn rec_case(force_warp : Bool) -> Unit raise {
  let rt = match
    DesktopRuntime::create(
      false,
      "Cairn recovery test",
      320.0,
      280.0,
      force_warp,
    ) {
    Ok(r) => r
    Err(e) => fail("runtime create failed: " + e)
  }
  let mut now = 1_000_000L
  match rt.render_if_needed(now, 1) {
    Err(e) => fail("initial render failed: " + e)
    Ok(rendered) =>
      if !rendered {
        fail("initial render skipped")
      }
  }
  let old_tex = match rt.demo_texture_id() {
    Some(id) => id
    None => fail("demo texture id missing")
  }
  // Establish click/color/focus and scroll state.
  let b = match rt.button_bounds() {
    Some(r) => r
    None => fail("button bounds missing")
  }
  match rt.inject_click_at(b.x + b.w / 2.0, b.y + b.h / 2.0, now) {
    Err(e) => fail("initial click failed: " + e)
    Ok(_) => ()
  }
  let vp = match rt.viewport_bounds() {
    Some(r) => r
    None => fail("viewport bounds missing")
  }
  match rt.inject_wheel_at(vp.x + vp.w / 2.0, vp.y + vp.h / 2.0, -1.0, now) {
    Err(e) => fail("initial wheel failed: " + e)
    Ok(_) => ()
  }
  let scroll_before = rt.scroll_y()
  let clicks_before = rt.click_count()
  let focus_before = rt.focus_id()
  if clicks_before != 1 || focus_before != rt.button_id() || scroll_before != 48.0 {
    fail("pre-fault state wrong")
  }
  // Inject a single recoverable device-removed fault at the next step render.
  rt.inject_next_fault_for_test(DeviceRemoved, "present", 1)
  now = now + 10_000L
  match rt.step(now, 1) {
    Err(e) => fail("faulted step did not recover: " + e)
    Ok((_events, rendered)) =>
      if !rendered {
        fail("recovered step did not render")
      }
  }
  if rt.recovery_count() != 1 {
    fail("recovery count did not increment: \{rt.recovery_count()}")
  }
  if rt.is_texture_valid(old_tex) {
    fail("old texture id still valid after recovery")
  }
  let new_tex = match rt.demo_texture_id() {
    Some(id) => id
    None => fail("new demo texture id missing")
  }
  if new_tex.slot == old_tex.slot && new_tex.generation == old_tex.generation {
    fail("texture id was reused after recovery")
  }
  if !rt.is_texture_valid(new_tex) {
    fail("new texture id is not valid")
  }
  if rt.scroll_y() != scroll_before || rt.click_count() != clicks_before ||
    rt.focus_id() != focus_before {
    fail("scroll/focus/click state lost across recovery")
  }
  let px = match
    rt.read_offscreen_pixel_at_dip(b.x + b.w - 4.0, b.y + b.h / 2.0) {
    Ok(p) => p
    Err(e) => fail("post-recovery pixel read failed: " + e)
  }
  rec_pixel_close(px, 0xFFCC6633U, "post-recovery button pixel")
  // Next input still works exactly once and renders.
  match rt.inject_click_at(b.x + b.w / 2.0, b.y + b.h / 2.0, now + 20_000L) {
    Err(e) => fail("next input failed: " + e)
    Ok(_) => ()
  }
  if rt.click_count() != clicks_before + 1 {
    fail("next input did not increment click once")
  }
  match rt.render_if_needed(now + 30_000L, 1) {
    Err(e) => fail("post-recovery next render failed: " + e)
    Ok(rendered) =>
      if !rendered {
        fail("next input did not render")
      }
  }
  // Fault injected at a normal resize_window call recovers once.
  rt.inject_next_fault_for_test(DeviceRemoved, "resize", 1)
  let old2 = match rt.demo_texture_id() {
    Some(id) => id
    None => fail("texture id missing before resize fault")
  }
  match rt.resize_window(400.0, 340.0) {
    Err(e) => fail("resize with injected fault failed: " + e)
    Ok(_) => ()
  }
  if rt.recovery_count() != 2 {
    fail("resize recovery count wrong: \{rt.recovery_count()}")
  }
  if rt.is_texture_valid(old2) {
    fail("old texture survived resize recovery")
  }
  let b2 = match rt.button_bounds() {
    Some(r) => r
    None => fail("post-resize button missing")
  }
  match rt.render_if_needed(now + 40_000L, 1) {
    Err(e) => fail("post-resize render failed: " + e)
    Ok(rendered) =>
      if !rendered {
        fail("post-resize did not render")
      }
  }
  let px2 = match rt.read_offscreen_pixel_at_dip(b2.x + b2.w - 4.0, b2.y + b2.h / 2.0) {
    Ok(p) => p
    Err(e) => fail("post-resize pixel read failed: " + e)
  }
  rec_pixel_close(px2, 0xFF3366CCU, "post-resize button pixel")
  rt.close()
  rt.close()
  if !rt.is_closed() {
    fail("runtime did not close")
  }
}

///|
test "hardware controlled fault recovery at step and resize" {
  rec_case(false)
}

///|
test "WARP controlled fault recovery at step and resize" {
  rec_case(true)
}

///|
test "persistent recoverable failure and ordinary error paths" {
  // Persistent failure: two injected faults -> one recovery retry, then closed safely.
  let rt = match
    DesktopRuntime::create(false, "Cairn persistent fault", 240.0, 200.0, true) {
    Ok(r) => r
    Err(e) => fail("runtime create failed: " + e)
  }
  let now = 1_000_000L
  match rt.render_if_needed(now, 1) {
    Ok(_) => ()
    Err(e) => fail("initial render failed: " + e)
  }
  let b = match rt.button_bounds() {
    Some(r) => r
    None => fail("button bounds missing")
  }
  ignore(rt.inject_click_at(b.x + 4.0, b.y + 4.0, now))
  rt.inject_next_fault_for_test(DeviceRemoved, "present", 2)
  match rt.step(now + 10_000L, 1) {
    Err(e) =>
      if !e.contains("recovery") && !e.contains("render/present") {
        fail("persistent failure error lacks diagnostics: " + e)
      }
    Ok(_) => fail("persistent failure unexpectedly succeeded")
  }
  if !rt.is_closed() {
    fail("persistent failure did not close runtime safely")
  }
  if rt.recovery_count() != 1 {
    fail("persistent failure retried more than once: \{rt.recovery_count()}")
  }
  // Ordinary error: no recovery attempt, error returned.
  let rt2 = match
    DesktopRuntime::create(false, "Cairn ordinary fault", 240.0, 200.0, true) {
    Ok(r) => r
    Err(e) => fail("runtime2 create failed: " + e)
  }
  match rt2.render_if_needed(now, 1) {
    Ok(_) => ()
    Err(e) => fail("runtime2 initial render failed: " + e)
  }
  let b2 = match rt2.button_bounds() {
    Some(r) => r
    None => fail("runtime2 button missing")
  }
  ignore(rt2.inject_click_at(b2.x + 4.0, b2.y + 4.0, now))
  rt2.inject_next_fault_for_test(Ordinary, "present", 1)
  match rt2.step(now + 10_000L, 1) {
    Err(_) => ()
    Ok(_) => fail("ordinary error was silently retried/succeeded")
  }
  if rt2.recovery_count() != 0 {
    fail("ordinary error triggered recovery")
  }
  rt2.close()
  // Target-rebuild category recovers renderer target without device loss.
  let rt3 = match
    DesktopRuntime::create(false, "Cairn target rebuild", 240.0, 200.0, true) {
    Ok(r) => r
    Err(e) => fail("runtime3 create failed: " + e)
  }
  match rt3.render_if_needed(now, 1) {
    Ok(_) => ()
    Err(e) => fail("runtime3 initial render failed: " + e)
  }
  let old = match rt3.demo_texture_id() {
    Some(id) => id
    None => fail("runtime3 texture missing")
  }
  let b3 = match rt3.button_bounds() {
    Some(r) => r
    None => fail("runtime3 button missing")
  }
  ignore(rt3.inject_click_at(b3.x + 4.0, b3.y + 4.0, now))
  rt3.inject_next_fault_for_test(TargetRebuild, "draw", 1)
  match rt3.step(now + 10_000L, 1) {
    Err(e) => fail("target rebuild recovery failed: " + e)
    Ok((_, rendered)) =>
      if !rendered {
        fail("target rebuild did not render")
      }
  }
  if rt3.recovery_count() != 1 || rt3.is_texture_valid(old) {
    fail("target rebuild recovery accounting/texture invalidation wrong")
  }
  rt3.close()
}
