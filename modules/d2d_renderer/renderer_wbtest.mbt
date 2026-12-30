// Whitebox tests for Direct2D renderer.
//
// Fixtures create a headless WARP D3D11 device with BGRA support (the same
// requirement DXGI device's borrowed device must satisfy). All rendering targets an
// offscreen texture and is verified via staging readback; nothing here is a
// hardware acceptance test.

///|
extern "C" fn cairn_d2d_fixture_create(flags : UInt32) -> UInt64 = "cairn_d2d_fixture_create"

///|
extern "C" fn cairn_d2d_fixture_device(handle : UInt64) -> UInt64 = "cairn_d2d_fixture_device"

///|
extern "C" fn cairn_d2d_fixture_refcount(handle : UInt64) -> Int32 = "cairn_d2d_fixture_refcount"

///|
extern "C" fn cairn_d2d_fixture_create_texture(
  handle : UInt64,
  width : Int32,
  height : Int32,
  argb : UInt32,
) -> UInt64 = "cairn_d2d_fixture_create_texture"

///|
extern "C" fn cairn_d2d_fixture_release_texture(texture : UInt64) -> Unit = "cairn_d2d_fixture_release_texture"

///|
extern "C" fn cairn_d2d_fixture_free(handle : UInt64) -> Unit = "cairn_d2d_fixture_free"

///|
fn fixture_with_flags(flags : UInt32) -> UInt64 raise {
  let fx = cairn_d2d_fixture_create(flags)
  if fx == 0UL {
    fail(
      "fixture_create failed at phase=\{phase_name(cairn_d2d_last_error_phase())} HRESULT=0x\{cairn_d2d_last_error_hr().reinterpret_as_uint().to_string(radix=16)}",
    )
  }
  fx
}

///|
fn fixture_with_bgra() -> UInt64 raise {
  // D3D11_CREATE_DEVICE_BGRA_SUPPORT = 0x20
  fixture_with_flags(0x20U)
}

///|
fn unwrap_renderer(res : Result[Renderer, String]) -> Renderer raise {
  match res {
    Ok(r) => r
    Err(e) => fail("Renderer::new failed: \{e}")
  }
}

///|
fn render_or_fail(
  renderer : Renderer,
  frame : @c.FrameSnapshot,
) -> @c.RenderStats raise {
  match renderer.render_frame(frame) {
    Ok(stats) => stats
    Err(e) => fail("Renderer::render failed: \{e}")
  }
}

///|
fn expect_render_err(
  renderer : Renderer,
  frame : @c.FrameSnapshot,
  context : String,
) -> String raise {
  match renderer.render_frame(frame) {
    Ok(_) => fail("\{context}: expected Err, got Ok")
    Err(e) => e
  }
}

///|
fn assert_contains(s : String, needle : String, context : String) -> Unit raise {
  if !s.contains(needle) {
    fail("\{context}: expected message '\{s}' to contain '\{needle}'")
  }
}

///|
fn r(x : Double, y : Double, w : Double, h : Double) -> @c.Rect {
  { x, y, w, h, }
}

///|
fn f(seq : Int64, scale : Double, items : Array[@c.DrawOp]) -> @c.FrameSnapshot {
  { seq, scale, commands: { items, }, damage: { rects: [], }, }
}

///|
fn channel_diff(a : UInt32, b : UInt32, shift : Int32) -> Int32 {
  let x = ((a >> shift) & 0xFFU).reinterpret_as_int()
  let y = ((b >> shift) & 0xFFU).reinterpret_as_int()
  if x >= y {
    x - y
  } else {
    y - x
  }
}

///|
fn pixel_close(actual : UInt32, expected : UInt32, tol : Int32) -> Bool {
  channel_diff(actual, expected, 24) <= tol &&
  channel_diff(actual, expected, 16) <= tol &&
  channel_diff(actual, expected, 8) <= tol &&
  channel_diff(actual, expected, 0) <= tol
}

///|
fn assert_pixel(
  renderer : Renderer,
  x : Int32,
  y : Int32,
  expected : UInt32,
  tol : Int32,
) -> Unit raise {
  match renderer.read_pixel(x, y) {
    Err(e) => fail("read_pixel(\{x},\{y}) failed: \{e}")
    Ok(actual) =>
      if !pixel_close(actual, expected, tol) {
        fail(
          "pixel(\{x},\{y}) expected 0x\{expected.to_string(radix=16)} got 0x\{actual.to_string(radix=16)} tol=\{tol}",
        )
      }
  }
}

///|
test "premultiply_argb color semantics" {
  assert_eq(premultiply_argb(0xFF336699U), 0xFF336699U)
  assert_eq(premultiply_argb(0x80336699U), 0x801A334DU)
  assert_eq(premultiply_argb(0x00000000U), 0x00000000U)
  assert_eq(premultiply_argb(0x00FFFFFFU), 0x00000000U)
  assert_eq(premultiply_argb(0xFF000000U), 0xFF000000U)
}

///|
test "Renderer::new rejects null device and non-positive size" {
  match Renderer::new(0UL, 8, 8) {
    Ok(_) => fail("expected null device to fail")
    Err(e) => assert_contains(e, "null", "null device")
  }
  let fx = fixture_with_bgra()
  let dev = cairn_d2d_fixture_device(fx)
  match Renderer::new(dev, 0, 8) {
    Ok(_) => fail("expected zero width to fail")
    Err(e) => assert_contains(e, "positive", "zero width")
  }
  match Renderer::new(dev, 8, -1) {
    Ok(_) => fail("expected negative height to fail")
    Err(e) => assert_contains(e, "positive", "negative height")
  }
  cairn_d2d_fixture_free(fx)
}

///|
test "Renderer rejects device without BGRA support" {
  let fx = fixture_with_flags(0U)
  let dev = cairn_d2d_fixture_device(fx)
  let before = cairn_d2d_fixture_refcount(fx)
  match Renderer::new(dev, 8, 8) {
    Ok(r) => {
      r.close()
      fail("expected non-BGRA device to fail")
    }
    Err(e) => {
      assert_contains(e, "device_no_bgra_support", "non-BGRA device")
      assert_contains(e, "HRESULT=0x", "non-BGRA device HRESULT")
    }
  }
  assert_eq(cairn_d2d_fixture_refcount(fx), before)
  cairn_d2d_fixture_free(fx)
}

///|
test "Renderer owns device reference and releases on close" {
  let fx = fixture_with_bgra()
  let dev = cairn_d2d_fixture_device(fx)
  let before = cairn_d2d_fixture_refcount(fx)
  let renderer = unwrap_renderer(Renderer::new(dev, 8, 8))
  assert_eq(renderer.width(), 8)
  assert_eq(renderer.height(), 8)
  assert_true(!renderer.is_closed())
  // The renderer holds its own reference; Direct2D objects hold more while
  // alive, so the count must strictly increase and return to baseline after
  // close.
  assert_true(cairn_d2d_fixture_refcount(fx) > before)
  renderer.close()
  assert_true(renderer.is_closed())
  assert_eq(cairn_d2d_fixture_refcount(fx), before)
  renderer.close()
  assert_eq(cairn_d2d_fixture_refcount(fx), before)
  match renderer.render_frame(f(1L, 1.0, [])) {
    Ok(_) => fail("expected render on closed renderer to fail")
    Err(e) => assert_contains(e, "closed", "closed render")
  }
  match renderer.read_pixel(0, 0) {
    Ok(_) => fail("expected read_pixel on closed renderer to fail")
    Err(e) => assert_contains(e, "closed", "closed read_pixel")
  }
  cairn_d2d_fixture_free(fx)
}

///|
test "Fill draws premultiplied BGRA in array order and clears each frame" {
  let fx = fixture_with_bgra()
  let dev = cairn_d2d_fixture_device(fx)
  let renderer = unwrap_renderer(Renderer::new(dev, 16, 16))
  let stats = render_or_fail(
    renderer,
    f(7L, 1.0, [
      Fill(r(0.0, 0.0, 8.0, 8.0), 0xFF336699U),
      Fill(r(4.0, 4.0, 8.0, 8.0), 0xFFCC8800U),
    ]),
  )
  assert_eq(stats.seq, 7L)
  assert_eq(stats.layout_us, 0L)
  assert_eq(stats.present_us, 0L)
  assert_true(stats.paint_us >= 0L)
  assert_pixel(renderer, 1, 1, 0xFF336699U, 0)
  assert_pixel(renderer, 2, 2, 0xFF336699U, 0)
  assert_pixel(renderer, 5, 5, 0xFFCC8800U, 0)
  assert_pixel(renderer, 10, 10, 0xFFCC8800U, 0)
  assert_pixel(renderer, 15, 15, 0x00000000U, 0)
  // Second frame must clear previous contents before painting.
  let _ = render_or_fail(
    renderer,
    f(8L, 1.0, [Fill(r(0.0, 0.0, 2.0, 2.0), 0xFFFF0000U)]),
  )
  assert_pixel(renderer, 1, 1, 0xFFFF0000U, 0)
  assert_pixel(renderer, 10, 10, 0x00000000U, 0)
  assert_pixel(renderer, 2, 2, 0x00000000U, 0)
  renderer.close()
  cairn_d2d_fixture_free(fx)
}

///|
test "Fill converts straight sRGB ARGB to premultiplied BGRA" {
  let fx = fixture_with_bgra()
  let dev = cairn_d2d_fixture_device(fx)
  let renderer = unwrap_renderer(Renderer::new(dev, 16, 16))
  let _ = render_or_fail(
    renderer,
    f(1L, 1.0, [Fill(r(0.0, 0.0, 16.0, 16.0), 0x80336699U)]),
  )
  let expected = premultiply_argb(0x80336699U)
  assert_pixel(renderer, 8, 8, expected, 2)
  renderer.close()
  cairn_d2d_fixture_free(fx)
}

///|
test "Blending composites source-over in premultiplied space" {
  let fx = fixture_with_bgra()
  let dev = cairn_d2d_fixture_device(fx)
  let renderer = unwrap_renderer(Renderer::new(dev, 16, 16))
  let _ = render_or_fail(
    renderer,
    f(1L, 1.0, [
      Fill(r(0.0, 0.0, 16.0, 16.0), 0xFF0000FFU),
      Fill(r(4.0, 4.0, 8.0, 8.0), 0x80FF0000U),
    ]),
  )
  // Semi-transparent red (a=128) over opaque blue:
  // out A=255, R≈128, G=0, B≈127.
  assert_pixel(renderer, 8, 8, 0xFF80007FU, 2)
  assert_pixel(renderer, 1, 1, 0xFF0000FFU, 0)
  renderer.close()
  cairn_d2d_fixture_free(fx)
}

///|
test "Line draws strokes and respects clip" {
  let fx = fixture_with_bgra()
  let dev = cairn_d2d_fixture_device(fx)
  let renderer = unwrap_renderer(Renderer::new(dev, 16, 16))
  let _ = render_or_fail(
    renderer,
    f(1L, 1.0, [Line(2.0, 5.5, 12.0, 5.5, 1.0, 0xFF00FF00U)]),
  )
  assert_pixel(renderer, 6, 5, 0xFF00FF00U, 1)
  assert_pixel(renderer, 6, 4, 0x00000000U, 0)
  assert_pixel(renderer, 6, 6, 0x00000000U, 0)
  assert_pixel(renderer, 1, 5, 0x00000000U, 0)
  assert_pixel(renderer, 13, 5, 0x00000000U, 0)
  // Clip the line to x in [4, 8).
  let _ = render_or_fail(
    renderer,
    f(2L, 1.0, [
      PushClip(r(4.0, 0.0, 4.0, 16.0)),
      Line(2.0, 5.5, 12.0, 5.5, 1.0, 0xFFFF0000U),
      PopClip,
    ]),
  )
  assert_pixel(renderer, 6, 5, 0xFFFF0000U, 1)
  assert_pixel(renderer, 2, 5, 0x00000000U, 0)
  assert_pixel(renderer, 10, 5, 0x00000000U, 0)
  renderer.close()
  cairn_d2d_fixture_free(fx)
}

///|
test "Clip intersects and uses right/bottom exclusive bounds" {
  let fx = fixture_with_bgra()
  let dev = cairn_d2d_fixture_device(fx)
  let renderer = unwrap_renderer(Renderer::new(dev, 16, 16))
  let _ = render_or_fail(
    renderer,
    f(1L, 1.0, [
      PushClip(r(0.0, 0.0, 8.0, 8.0)),
      PushClip(r(2.0, 2.0, 10.0, 10.0)),
      Fill(r(0.0, 0.0, 16.0, 16.0), 0xFF112233U),
      PopClip,
      PopClip,
      Fill(r(0.0, 0.0, 2.0, 2.0), 0xFF445566U),
    ]),
  )
  // Intersection is [2,8) x [2,8).
  assert_pixel(renderer, 2, 2, 0xFF112233U, 0)
  assert_pixel(renderer, 7, 7, 0xFF112233U, 0)
  assert_pixel(renderer, 1, 2, 0x00000000U, 0)
  assert_pixel(renderer, 8, 2, 0x00000000U, 0)
  assert_pixel(renderer, 2, 1, 0x00000000U, 0)
  assert_pixel(renderer, 2, 8, 0x00000000U, 0)
  // Clip restored after pops.
  assert_pixel(renderer, 0, 0, 0xFF445566U, 0)
  assert_pixel(renderer, 1, 1, 0xFF445566U, 0)
  renderer.close()
  cairn_d2d_fixture_free(fx)
}

///|
test "Offset accumulates, restores, and transforms clips" {
  let fx = fixture_with_bgra()
  let dev = cairn_d2d_fixture_device(fx)
  let renderer = unwrap_renderer(Renderer::new(dev, 16, 16))
  let _ = render_or_fail(
    renderer,
    f(1L, 1.0, [
      PushOffset(2.0, 1.0),
      Fill(r(0.0, 0.0, 2.0, 2.0), 0xFF111111U),
      PushOffset(1.0, 1.0),
      Fill(r(0.0, 0.0, 1.0, 1.0), 0xFF222222U),
      PushClip(r(1.0, 1.0, 1.0, 1.0)),
      Fill(r(0.0, 0.0, 16.0, 16.0), 0xFF333333U),
      PopClip,
      PopOffset,
      PopOffset,
      Fill(r(0.0, 0.0, 1.0, 1.0), 0xFF444444U),
    ]),
  )
  // First fill at (2,1)-(4,3).
  assert_pixel(renderer, 2, 1, 0xFF111111U, 0)
  assert_pixel(renderer, 3, 1, 0xFF111111U, 0)
  assert_pixel(renderer, 0, 0, 0xFF444444U, 0)
  assert_pixel(renderer, 4, 1, 0x00000000U, 0)
  // Nested offset fill at (3,2), then clip rect (1,1,1,1) under offset
  // (3,2) transforms to pixel (4,3).
  assert_pixel(renderer, 3, 2, 0xFF222222U, 0)
  assert_pixel(renderer, 4, 3, 0xFF333333U, 0)
  // Pixel outside the transformed clip keeps the earlier fill.
  assert_pixel(renderer, 2, 2, 0xFF111111U, 0)
  assert_pixel(renderer, 5, 3, 0x00000000U, 0)
  renderer.close()
  cairn_d2d_fixture_free(fx)
}

///|
test "Scale maps DIP coordinates to physical pixels" {
  let fx = fixture_with_bgra()
  let dev = cairn_d2d_fixture_device(fx)
  let renderer = unwrap_renderer(Renderer::new(dev, 16, 16))
  let _ = render_or_fail(
    renderer,
    f(1L, 2.0, [Fill(r(1.0, 1.0, 2.0, 2.0), 0xFF00AAFFU)]),
  )
  // DIP [1,3) x [1,3) at scale 2 -> physical [2,6) x [2,6).
  assert_pixel(renderer, 2, 2, 0xFF00AAFFU, 0)
  assert_pixel(renderer, 5, 5, 0xFF00AAFFU, 0)
  assert_pixel(renderer, 1, 2, 0x00000000U, 0)
  assert_pixel(renderer, 6, 2, 0x00000000U, 0)
  assert_pixel(renderer, 2, 6, 0x00000000U, 0)
  renderer.close()
  cairn_d2d_fixture_free(fx)
}

///|
test "PopClip and PopOffset report stack errors atomically" {
  let fx = fixture_with_bgra()
  let dev = cairn_d2d_fixture_device(fx)
  let renderer = unwrap_renderer(Renderer::new(dev, 8, 8))
  let _ = render_or_fail(
    renderer,
    f(1L, 1.0, [Fill(r(0.0, 0.0, 8.0, 8.0), 0xFFABCDEFU)]),
  )
  let e1 = expect_render_err(
    renderer,
    f(2L, 1.0, [Fill(r(0.0, 0.0, 8.0, 8.0), 0xFFFF0000U), PopClip]),
    "PopClip underflow",
  )
  assert_contains(e1, "PopClip", "PopClip underflow")
  assert_contains(e1, "underflow", "PopClip underflow")
  let e2 = expect_render_err(
    renderer,
    f(3L, 1.0, [PopOffset]),
    "PopOffset underflow",
  )
  assert_contains(e2, "PopOffset", "PopOffset underflow")
  let e3 = expect_render_err(
    renderer,
    f(4L, 1.0, [PushClip(r(0.0, 0.0, 4.0, 4.0)), PopOffset]),
    "typed stack mismatch clip/offset",
  )
  assert_contains(e3, "PopOffset", "type mismatch")
  assert_contains(e3, "PushClip", "type mismatch")
  let e4 = expect_render_err(
    renderer,
    f(5L, 1.0, [PushOffset(1.0, 1.0), PopClip]),
    "typed stack mismatch offset/clip",
  )
  assert_contains(e4, "PopClip", "type mismatch 2")
  assert_contains(e4, "PushOffset", "type mismatch 2")
  let e5 = expect_render_err(
    renderer,
    f(6L, 1.0, [PushClip(r(0.0, 0.0, 4.0, 4.0))]),
    "unbalanced PushClip",
  )
  assert_contains(e5, "unbalanced", "unbalanced PushClip")
  let e6 = expect_render_err(
    renderer,
    f(7L, 1.0, [PushOffset(1.0, 1.0)]),
    "unbalanced PushOffset",
  )
  assert_contains(e6, "unbalanced", "unbalanced PushOffset")
  // Failed frames were rejected before painting: initial fill remains.
  assert_pixel(renderer, 4, 4, 0xFFABCDEFU, 0)
  renderer.close()
  cairn_d2d_fixture_free(fx)
}

///|
test "Text, Image and resize render through Direct2D" {
  let fx = fixture_with_bgra()
  let dev = cairn_d2d_fixture_device(fx)
  let renderer = unwrap_renderer(Renderer::new(dev, 32, 32))
  let _ = render_or_fail(
    renderer,
    f(1L, 1.0, [
      Fill(r(0.0, 0.0, 32.0, 32.0), 0xFF000000U),
      Text("A", r(2.0, 2.0, 28.0, 28.0), 20.0, 0xFFFFFFFFU),
    ]),
  )
  let mut found_text = false
  for y in 0..<32 {
    for x in 0..<32 {
      match renderer.read_pixel(x, y) {
        Ok(px) =>
          if ((px >> 16) & 0xFFU) > 128U {
            found_text = true
          }
        Err(_) => ()
      }
    }
  }
  if !found_text {
    fail("Text did not draw any bright glyph pixels")
  }
  let e1 = expect_render_err(
    renderer,
    f(2L, 1.0, [
      Text("x", r(0.0, 0.0, 8.0, 8.0), 0.0, 0xFFFFFFFFU),
    ]),
    "zero font size",
  )
  assert_contains(e1, "font size", "zero font size")
  let e2 = expect_render_err(
    renderer,
    f(3L, 1.0, [Image({ slot: 1, generation: 1, }, r(0.0, 0.0, 8.0, 8.0))]),
    "unbound image",
  )
  assert_contains(e2, "not bound", "unbound image")
  let tex = cairn_d2d_fixture_create_texture(fx, 4, 4, 0xFF00FF00U)
  if tex == 0UL {
    fail("fixture texture creation failed")
  }
  match renderer.bind_image({ slot: 1, generation: 1, }, tex) {
    Ok(_) => ()
    Err(e) => fail("bind_image failed: \{e}")
  }
  let _ = render_or_fail(
    renderer,
    f(4L, 1.0, [
      Fill(r(0.0, 0.0, 32.0, 32.0), 0xFF000000U),
      Image({ slot: 1, generation: 1, }, r(4.0, 4.0, 16.0, 16.0)),
    ]),
  )
  match renderer.read_pixel(8, 8) {
    Ok(px) =>
      if !pixel_close(px, 0xFF00FF00U, 2) {
        fail("image pixel mismatch 0x\{px.to_string(radix=16)}")
      }
    Err(e) => fail(e)
  }
  renderer.clear_images()
  cairn_d2d_fixture_release_texture(tex)
  match renderer.resize(16, 16) {
    Ok(_) => ()
    Err(e) => fail("resize failed: \{e}")
  }
  assert_eq(renderer.width(), 16)
  assert_eq(renderer.height(), 16)
  let _ = render_or_fail(
    renderer,
    f(5L, 1.0, [Fill(r(0.0, 0.0, 16.0, 16.0), 0xFF112233U)]),
  )
  assert_pixel(renderer, 1, 1, 0xFF112233U, 0)
  renderer.close()
  cairn_d2d_fixture_free(fx)
}

///|
test "Renderer validates rects, lines, scale, and pixel bounds" {
  let fx = fixture_with_bgra()
  let dev = cairn_d2d_fixture_device(fx)
  let renderer = unwrap_renderer(Renderer::new(dev, 8, 8))
  let e1 = expect_render_err(
    renderer,
    f(1L, 0.0, [Fill(r(0.0, 0.0, 1.0, 1.0), 0xFFFFFFFFU)]),
    "zero scale",
  )
  assert_contains(e1, "scale", "zero scale")
  let e2 = expect_render_err(
    renderer,
    f(2L, 1.0, [Fill(r(0.0, 0.0, -1.0, 1.0), 0xFFFFFFFFU)]),
    "negative rect",
  )
  assert_contains(e2, "non-negative", "negative rect")
  let e3 = expect_render_err(
    renderer,
    f(3L, 1.0, [Line(0.0, 0.0, 1.0, 1.0, -2.0, 0xFFFFFFFFU)]),
    "negative line width",
  )
  assert_contains(e3, "non-negative", "negative line width")
  // Empty rects and empty clips are no-ops, not errors.
  let _ = render_or_fail(
    renderer,
    f(4L, 1.0, [
      Fill(r(0.0, 0.0, 0.0, 4.0), 0xFFFFFFFFU),
      PushClip(r(0.0, 0.0, 0.0, 0.0)),
      Fill(r(0.0, 0.0, 8.0, 8.0), 0xFFFFFFFFU),
      PopClip,
    ]),
  )
  assert_pixel(renderer, 4, 4, 0x00000000U, 0)
  match renderer.read_pixel(-1, 0) {
    Ok(_) => fail("expected out-of-bounds read to fail")
    Err(e) => assert_contains(e, "outside", "negative x read")
  }
  match renderer.read_pixel(8, 0) {
    Ok(_) => fail("expected out-of-bounds read to fail")
    Err(e) => assert_contains(e, "outside", "x == width read")
  }
  match renderer.read_pixel(0, 8) {
    Ok(_) => fail("expected out-of-bounds read to fail")
    Err(e) => assert_contains(e, "outside", "y == height read")
  }
  renderer.close()
  cairn_d2d_fixture_free(fx)
}

///|
test "Renderer satisfies the @c.Renderer contract trait" {
  let fx = fixture_with_bgra()
  let dev = cairn_d2d_fixture_device(fx)
  let renderer = unwrap_renderer(Renderer::new(dev, 8, 8))
  let frame = f(9L, 1.0, [Fill(r(0.0, 0.0, 4.0, 4.0), 0xFF010203U)])
  let stats = match @c.Renderer::render(renderer, frame) {
    Ok(s) => s
    Err(e) => fail("trait render failed: \{e}")
  }
  assert_eq(stats.seq, 9L)
  assert_pixel(renderer, 1, 1, 0xFF010203U, 0)
  renderer.close()
  cairn_d2d_fixture_free(fx)
}
