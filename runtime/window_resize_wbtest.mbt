///|
test "showcase redraws on native resize without keyboard input" {
  let rt = match R4ShowcaseRuntime::create_with_options(ShowcaseVector, false, "Resize", 600.0, 400.0, true, "native") {
    Ok(v) => v
    Err(e) => fail(e)
  }
  defer rt.close()
  match rt.render_frame(1L, 0) {
    Ok(true) => ()
    _ => fail("first frame failed")
  }
  // Bypass the runtime's programmatic resize helper, like a window border drag.
  match rt.win.resize(720.0, 480.0) {
    Err(e) => fail(e.message())
    Ok(_) => ()
  }
  match rt.render_frame(2L, 0) {
    Ok(true) => ()
    Ok(false) => fail("native resize skipped")
    Err(e) => fail(e)
  }
  assert_eq(rt.graphics.width_px(), rt.win.width_px())
  assert_eq(rt.graphics.height_px(), rt.win.height_px())
  match rt.render_frame(3L, 0) {
    Ok(false) => ()
    _ => fail("idle window kept rendering")
  }
}

///|
test "worksheet redraws on native resize without keyboard input" {
  let rt = match R4WorksheetRuntime::create_isolated(false, "Resize", 600.0, 400.0, true, 20, 100) {
    Ok(v) => v
    Err(e) => fail(e)
  }
  defer rt.close()
  match rt.render_frame(1L, 0) {
    Ok(true) => ()
    _ => fail("first frame failed")
  }
  // Bypass the runtime's programmatic resize helper, like a window border drag.
  match rt.win.resize(720.0, 480.0) {
    Err(e) => fail(e.message())
    Ok(_) => ()
  }
  match rt.render_frame(2L, 0) {
    Ok(true) => ()
    Ok(false) => fail("native resize skipped")
    Err(e) => fail(e)
  }
  assert_eq(rt.graphics.width_px(), rt.win.width_px())
  assert_eq(rt.graphics.height_px(), rt.win.height_px())
  match rt.render_frame(3L, 0) {
    Ok(false) => ()
    _ => fail("idle window kept rendering")
  }
}

///|
test "source viewport round trip excludes title and preserves scrolled selection" {
  let view = math_source_viewport({ x: 12.0, y: 55.0, w: 230.0, h: 120.0 })
  assert_false(view.contains(25.0, 61.0))
  let r = view.client_rect({ x: 2.5, y: -3.25, w: 12.0, h: 20.0 })
  assert_eq(view.local_point(r.x, r.y), (2.5, -3.25))
  assert_true(view.contains(r.x, r.y + 10.0))
  assert_false(view.contains(view.bounds.x + view.bounds.w, r.y + 10.0))
}
