// D05/R3.1.1 pure size/layout tests. These exercise the checked arithmetic
// boundaries without allocating any large texture or pixel buffer.

///|
fn size_test_layer(id : Int32, w : Double, h : Double, color : UInt32) -> Layer {
  {
    id,
    x: 0.0,
    y: 0.0,
    w,
    h,
    color,
    alpha: 1.0,
    scale: 1.0,
    generation: 1,
    children: [],
  }
}

///|
test "pure size checks: Int32 boundary, device limit, bytes and negatives" {
  // 46340^2 fits signed Int32; 46341^2 overflows it. The division upper bound
  // must reject the latter before multiplying.
  match checked_pixel_count(46340, 46340, 2147483647) {
    Ok(n) =>
      if n != 2147395600 {
        fail("46340^2 produced wrong Int32 count: \{n}")
      }
    Err(e) => fail("46340^2 should fit Int32: \{e}")
  }
  match checked_pixel_count(46341, 46341, 2147483647) {
    Ok(n) => fail("46341^2 must be rejected, got \{n}")
    Err(_) => ()
  }
  match checked_pixel_count(46340, 46341, 2147483647) {
    Ok(n) =>
      if n != 2147441940 {
        fail("last adjacent product below Int32 max wrong: \{n}")
      }
    Err(e) => fail("46340*46341 still fits Int32: \{e}")
  }
  match checked_pixel_count(46340, 46342, 2147483647) {
    Ok(n) => fail("46340*46342 must be rejected, got \{n}")
    Err(_) => ()
  }
  match checked_pixel_count(65536, 65536, 2147483647) {
    Ok(n) => fail("65536^2 must be rejected, got \{n}")
    Err(_) => ()
  }
  match checked_pixel_count(1, 1, 2147483647) {
    Ok(n) => if n != 1 { fail("1x1 pixel count wrong: \{n}") }
    Err(e) => fail("1x1 pixel count failed: \{e}")
  }
  // Zero and negative dimensions are rejected before any multiplication.
  match checked_pixel_count(0, 8, 2147483647) {
    Ok(_) => fail("zero width must fail")
    Err(_) => ()
  }
  match checked_pixel_count(8, 0, 2147483647) {
    Ok(_) => fail("zero height must fail")
    Err(_) => ()
  }
  match checked_pixel_count(-1, 8, 2147483647) {
    Ok(_) => fail("negative width must fail")
    Err(_) => ()
  }
  match checked_pixel_count(8, -1, 2147483647) {
    Ok(_) => fail("negative height must fail")
    Err(_) => ()
  }
  // 65536 x 65536 exceeds the D3D11 device dimension cap without allocation.
  match checked_texture_layout(65536, 65536) {
    Ok(l) => fail("65536x65536 layout must fail: pixels=\{l.pixels}")
    Err(_) => ()
  }
  match checked_texture_layout(16385, 1) {
    Ok(_) => fail("16385 width must exceed device limit")
    Err(_) => ()
  }
  match checked_texture_layout(1, 16385) {
    Ok(_) => fail("16385 height must exceed device limit")
    Err(_) => ()
  }
  match checked_texture_layout(-1, 8) {
    Ok(_) => fail("negative layout width must fail")
    Err(_) => ()
  }
  match checked_texture_layout(8, 0) {
    Ok(_) => fail("zero layout height must fail")
    Err(_) => ()
  }
  // Device-maximum layout is pure arithmetic: no buffer is allocated.
  match checked_texture_layout(16384, 16384) {
    Ok(l) =>
      if l.pixels != 268435456 || l.row_bytes != 65536 || l.bytes != 1073741824 {
        fail(
          "16384^2 layout wrong: pixels=\{l.pixels} row=\{l.row_bytes} bytes=\{l.bytes}",
        )
      }
    Err(e) => fail("16384^2 layout should be valid arithmetic: \{e}")
  }
  match checked_texture_layout(8, 8) {
    Ok(l) =>
      if l.pixels != 64 || l.row_bytes != 32 || l.bytes != 256 {
        fail(
          "8x8 layout wrong: pixels=\{l.pixels} row=\{l.row_bytes} bytes=\{l.bytes}",
        )
      }
    Err(e) => fail("8x8 layout failed: \{e}")
  }
  // Byte count target boundary: 536870911*4 fits Int32, 536870912*4 does not.
  match checked_rgba8_bytes(536870911, 2147483647) {
    Ok(b) => if b != 2147483644 { fail("byte boundary wrong: \{b}") }
    Err(e) => fail("last Int32 byte count should fit: \{e}")
  }
  match checked_rgba8_bytes(536870912, 2147483647) {
    Ok(b) => fail("536870912*4 must be rejected, got \{b}")
    Err(_) => ()
  }
  match checked_rgba8_bytes(0, 2147483647) {
    Ok(_) => fail("zero pixels must fail byte check")
    Err(_) => ()
  }
  match checked_rgba8_bytes(-1, 2147483647) {
    Ok(_) => fail("negative pixels must fail byte check")
    Err(_) => ()
  }
}

///|
test "pure RowPitch and short-buffer checks" {
  match checked_readback_layout(4, 3, 16, 48) {
    Ok(l) =>
      if l.pixels != 12 || l.row_bytes != 16 || l.bytes != 48 {
        fail("tight readback layout wrong: \{l.bytes}")
      }
    Err(e) => fail("tight RowPitch readback should pass: \{e}")
  }
  // Padded staging RowPitch is valid when it is at least the packed row bytes.
  match checked_readback_layout(4, 3, 20, 48) {
    Ok(_) => ()
    Err(e) => fail("padded RowPitch readback should pass: \{e}")
  }
  match checked_readback_layout(4, 3, 15, 48) {
    Ok(_) => fail("RowPitch below packed row bytes must fail")
    Err(_) => ()
  }
  match checked_readback_layout(4, 3, -4, 48) {
    Ok(_) => fail("negative RowPitch must fail")
    Err(_) => ()
  }
  match checked_readback_layout(4, 3, 16, 47) {
    Ok(_) => fail("short readback buffer must fail")
    Err(_) => ()
  }
  match checked_readback_layout(4, 3, 16, 49) {
    Ok(_) => fail("oversized readback buffer must fail exact check")
    Err(_) => ()
  }
  match checked_readback_layout(4, 3, 16, -1) {
    Ok(_) => fail("negative buffer length must fail")
    Err(_) => ()
  }
  match checked_readback_layout(-4, 3, 16, 48) {
    Ok(_) => fail("negative readback width must fail")
    Err(_) => ()
  }
  match checked_readback_layout(65536, 65536, 262144, 0) {
    Ok(_) => fail("over-limit readback dimensions must fail")
    Err(_) => ()
  }
  // Previous frame buffer length validation.
  match checked_previous_buffer_length(63, 8, 8) {
    Ok(_) => fail("63-pixel prev for 8x8 must fail")
    Err(_) => ()
  }
  match checked_previous_buffer_length(64, 8, 8) {
    Ok(l) => if l.pixels != 64 { fail("prev layout pixels wrong") }
    Err(e) => fail("64-pixel prev for 8x8 should pass: \{e}")
  }
  match checked_previous_buffer_length(65, 8, 8) {
    Ok(_) => ()
    Err(e) => fail("larger prev buffer should pass: \{e}")
  }
  match checked_previous_buffer_length(-1, 8, 8) {
    Ok(_) => fail("negative prev length must fail")
    Err(_) => ()
  }
  match checked_previous_buffer_length(0, 65536, 65536) {
    Ok(_) => fail("over-limit prev dimensions must fail")
    Err(_) => ()
  }
}

///|
test "checked render entries reject huge, negative and short buffers without allocating" {
  let bg = 0xFF000000U
  // Huge/negative requests fail before any Array::make allocation.
  match render_full_checked([], 65536, 65536, 0.0, 0.0, bg) {
    Ok(_) => fail("65536^2 render_full_checked must fail")
    Err(_) => ()
  }
  match render_full_checked([], 46341, 46341, 0.0, 0.0, bg) {
    Ok(_) => fail("46341^2 render_full_checked must fail")
    Err(_) => ()
  }
  match render_full_checked([], -1, 4, 0.0, 0.0, bg) {
    Ok(_) => fail("negative width render_full_checked must fail")
    Err(_) => ()
  }
  match render_full_checked([], 4, 0, 0.0, 0.0, bg) {
    Ok(_) => fail("zero height render_full_checked must fail")
    Err(_) => ()
  }
  let full_plan : CompositorPlan = {
    reuse: false,
    full_redraw: true,
    redraw_area: 0.0,
    retained_pixels: 0,
    strips: [],
    reason: "test fallback",
  }
  match
    render_incremental_checked(
      [],
      0.0,
      0.0,
      [],
      full_plan,
      65536,
      65536,
      0.0,
      0.0,
      bg,
    ) {
    Ok(_) => fail("65536^2 render_incremental_checked must fail")
    Err(_) => ()
  }
  match
    render_incremental_checked([], 0.0, 0.0, [], full_plan, 8, -8, 0.0, 0.0, bg) {
    Ok(_) => fail("negative height render_incremental_checked must fail")
    Err(_) => ()
  }
  // Region checks reject over-limit, negative and non-finite bounds with no
  // large allocation; an empty region stays an empty success.
  match
    render_region_checked(
      [],
      0.0,
      0.0,
      { x: 0.0, y: 0.0, w: 65536.0, h: 65536.0, },
      bg,
    ) {
    Ok(_) => fail("65536^2 render_region_checked must fail")
    Err(_) => ()
  }
  match
    render_region_checked(
      [],
      0.0,
      0.0,
      { x: 0.0, y: 0.0, w: -4.0, h: 4.0, },
      bg,
    ) {
    Ok(_) => fail("negative region width must fail")
    Err(_) => ()
  }
  match
    render_region_checked(
      [],
      0.0,
      0.0,
      { x: 0.0 / 0.0, y: 0.0, w: 4.0, h: 4.0, },
      bg,
    ) {
    Ok(_) => fail("NaN region x must fail")
    Err(_) => ()
  }
  match
    render_region_checked([], 0.0, 0.0, { x: 0.0, y: 0.0, w: 0.0, h: 0.0, }, bg) {
    Ok(out) => if out.length() != 0 { fail("empty region should be empty") }
    Err(e) => fail("empty region should succeed: \{e}")
  }
  // Small valid paths still match the legacy render result.
  let layer = size_test_layer(1, 4.0, 4.0, 0xFF112233U)
  let layers : Array[Layer] = [layer]
  let checked_full = match render_full_checked(layers, 4, 4, 0.0, 0.0, bg) {
    Ok(out) => out
    Err(e) => fail("small render_full_checked failed: \{e}")
  }
  let legacy_full = render_full(layers, 4, 4, 0.0, 0.0, bg)
  if compare_pixels(legacy_full, checked_full, 4).different {
    fail("render_full_checked differs from legacy on small valid frame")
  }
  let region = match
    render_region_checked(
      layers,
      0.0,
      0.0,
      { x: 1.0, y: 1.0, w: 2.0, h: 2.0, },
      bg,
    ) {
    Ok(out) => out
    Err(e) => fail("small render_region_checked failed: \{e}")
  }
  if region.length() != 4 {
    fail("2x2 render_region_checked length wrong: \{region.length()}")
  }
  let pool = match MockTexturePool::new(4, 1) {
    Ok(p) => p
    Err(e) => fail("pool create failed: \{e}")
  }
  let plan = plan_scroll(layer, 0.0, 0.0, 0.0, 1.0, 4.0, 4.0, pool, 1)
  if !plan.reuse || plan.full_redraw {
    fail("expected reuse plan for checked incremental test: \{plan.reason}")
  }
  let short_prev : Array[UInt32] = Array::make(8, bg)
  match
    render_incremental_checked(
      short_prev, 0.0, 0.0, layers, plan, 4, 4, 0.0, 1.0, bg,
    ) {
    Ok(_) => fail("short prev buffer must fail render_incremental_checked")
    Err(_) => ()
  }
  let checked_inc = match
    render_incremental_checked(
      legacy_full, 0.0, 0.0, layers, plan, 4, 4, 0.0, 1.0, bg,
    ) {
    Ok(out) => out
    Err(e) => fail("valid render_incremental_checked failed: \{e}")
  }
  let full_target = render_full(layers, 4, 4, 0.0, 1.0, bg)
  let diff = compare_pixels(full_target, checked_inc, 4)
  if diff.different {
    fail("checked incremental differs from full: \{diff.describe()}")
  }
}
