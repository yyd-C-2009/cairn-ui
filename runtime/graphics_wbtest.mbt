// Native integration tests for the runtime graphics layers. These use real
// hidden Win32 windows and real DXGI/D3D11/Direct2D/DirectWrite devices on the
// current machine; they verify actual back-buffer pixels, not only mock data.

///|
fn open_hidden_window(
  title : String,
  width_dip : Double,
  height_dip : Double,
) -> @win32_window.Win32Window raise {
  match @win32_window.create_hidden_window(title, width_dip, height_dip) {
    Ok(win) => win
    Err(e) => fail("create_hidden_window failed: " + e.message())
  }
}

///|
fn must_stack(
  res : Result[GraphicsStack, String],
  context : String,
) -> GraphicsStack raise {
  match res {
    Ok(s) => s
    Err(e) => fail("\{context}: \{e}")
  }
}

///|
fn check_pixel_close(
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
        "\{context}: expected 0x\{expected.to_string(radix=16)} got 0x\{actual.to_string(radix=16)} (channel shift \{shift} diff \{diff})",
      )
    }
  }
}

///|
fn sample_dip(
  stack : GraphicsStack,
  x_dip : Double,
  y_dip : Double,
  scale : Double,
  context : String,
) -> UInt32 raise {
  let px = (x_dip * scale).to_int()
  let py = (y_dip * scale).to_int()
  match stack.read_backbuffer_pixel(px, py) {
    Ok(p) => p
    Err(e) => fail("\{context}: read_backbuffer_pixel(\{px},\{py}) failed: \{e}")
  }
}

///|
fn snapshot(
  seq : Int64,
  scale : Double,
  items : Array[@c.DrawOp],
) -> @c.FrameSnapshot {
  { seq, scale, commands: { items, }, damage: { rects: [], }, }
}

///|
fn premultiplied_red_bytes(width : Int32, height : Int32) -> Bytes {
  let count = width * height
  let arr : FixedArray[Byte] = FixedArray::make(count * 4, b'\x00')
  for i in 0..<count {
    // BGRA memory, premultiplied 50% red: B=0, G=0, R=128, A=128.
    arr[i * 4] = b'\x00'
    arr[i * 4 + 1] = b'\x00'
    arr[i * 4 + 2] = b'\x80'
    arr[i * 4 + 3] = b'\x80'
  }
  Bytes::from_array(arr[:])
}

///|
test "window and device layer: hardware and WARP clear, resize, present" {
  ignore(@win32_window.init_dpi_awareness())
  let win = open_hidden_window("Cairn runtime device test", 160.0, 120.0)
  let win_w = win.width_px()
  let win_h = win.height_px()
  if win.hwnd() == 0UL || win_w <= 0 || win_h <= 0 {
    fail("hidden window did not create a valid client area")
  }
  let scale = win.scale()
  let stack = must_stack(
    GraphicsStack::create(win.hwnd(), win_w, win_h, false),
    "hardware stack create",
  )
  let info = stack.device_info()
  if info.owns_window {
    fail("external HWND must be borrowed, not owned by the DXGI device")
  }
  if info.format != @dxgi_device.DXGI_FORMAT_B8G8R8A8_UNORM {
    fail("unexpected swapchain format \{info.format_name}")
  }
  if info.is_warp {
    fail("expected hardware device for non-WARP stack")
  }
  println(
    "runtime hardware device: adapter=[\{info.adapter.description}] luid=\{info.adapter.luid.to_string()} feature=\{info.feature_level_name} effect=\{info.swap_effect_name}",
  )
  let clear_frame = snapshot(
    1L,
    scale,
    [
      @c.DrawOp::Fill(
        { x: 0.0, y: 0.0, w: win_w.to_double() / scale, h: win_h.to_double() / scale },
        0xFF204060U,
      ),
    ],
  )
  match stack.render_to_backbuffer(clear_frame, 10L) {
    Err(e) => fail("hardware clear render failed: " + e)
    Ok(_) => ()
  }
  let center = match stack.read_backbuffer_pixel(win_w / 2, win_h / 2) {
    Ok(p) => p
    Err(e) => fail("hardware backbuffer read failed: " + e)
  }
  check_pixel_close(center, 0xFF204060U, 1, "hardware clear")
  match stack.present(0) {
    Ok(p) => if p.elapsed_us < 0L { fail("negative present time") }
    Err(e) => fail("hardware present failed: " + e)
  }
  // Resize the window and swapchain target, then redraw and check the new size.
  match win.resize(220.0, 160.0) {
    Ok(_) => ()
    Err(e) => fail("window resize failed: " + e.message())
  }
  ignore(win.pump())
  let new_w = win.width_px()
  let new_h = win.height_px()
  if new_w <= 0 || new_h <= 0 {
    fail("resized window has non-positive client size")
  }
  match stack.resize(new_w, new_h) {
    Ok(_) => ()
    Err(e) => fail("stack resize failed: " + e)
  }
  let resized_frame = snapshot(
    2L,
    scale,
    [
      @c.DrawOp::Fill(
        { x: 0.0, y: 0.0, w: new_w.to_double() / scale, h: new_h.to_double() / scale },
        0xFF336699U,
      ),
    ],
  )
  match stack.render_to_backbuffer(resized_frame, 10L) {
    Err(e) => fail("resized render failed: " + e)
    Ok(_) => ()
  }
  let resized_center = match stack.read_backbuffer_pixel(new_w / 2, new_h / 2) {
    Ok(p) => p
    Err(e) => fail("resized backbuffer read failed: " + e)
  }
  check_pixel_close(resized_center, 0xFF336699U, 1, "resized clear")
  match stack.present(0) {
    Ok(_) => ()
    Err(e) => fail("resized present failed: " + e)
  }
  stack.close()
  win.close()

  // Explicit WARP path is tested separately from hardware.
  let warp_win = open_hidden_window("Cairn runtime WARP test", 96.0, 64.0)
  let warp_stack = must_stack(
    GraphicsStack::create(warp_win.hwnd(), warp_win.width_px(), warp_win.height_px(), true),
    "WARP stack create",
  )
  let warp_info = warp_stack.device_info()
  if !warp_info.is_warp {
    fail("explicit WARP stack did not report is_warp")
  }
  let warp_scale = warp_win.scale()
  let warp_frame = snapshot(
    1L,
    warp_scale,
    [
      @c.DrawOp::Fill(
        {
          x: 0.0,
          y: 0.0,
          w: warp_win.width_px().to_double() / warp_scale,
          h: warp_win.height_px().to_double() / warp_scale,
        },
        0xFF996633U,
      ),
    ],
  )
  match warp_stack.render_to_backbuffer(warp_frame, 5L) {
    Err(e) => fail("WARP render failed: " + e)
    Ok(_) => ()
  }
  let warp_center = match
    warp_stack.read_backbuffer_pixel(warp_win.width_px() / 2, warp_win.height_px() / 2) {
    Ok(p) => p
    Err(e) => fail("WARP backbuffer read failed: " + e)
  }
  check_pixel_close(warp_center, 0xFF996633U, 1, "WARP clear")
  match warp_stack.present(0) {
    Ok(_) => ()
    Err(e) => fail("WARP present failed: " + e)
  }
  warp_stack.close()
  warp_win.close()
}

///|
test "renderer to screen: clip, offset, asymmetric blocks and resize" {
  ignore(@win32_window.init_dpi_awareness())
  let win = open_hidden_window("Cairn runtime rendering test", 180.0, 140.0)
  let stack = must_stack(
    GraphicsStack::create(win.hwnd(), win.width_px(), win.height_px(), false),
    "rendering stack create",
  )
  let scale = win.scale()
  let width_dip = stack.width_px().to_double() / scale
  let height_dip = stack.height_px().to_double() / scale
  let frame = snapshot(
    1L,
    scale,
    [
      @c.DrawOp::Fill({ x: 0.0, y: 0.0, w: width_dip, h: height_dip }, 0xFF101010U),
      // Asymmetric red block.
      @c.DrawOp::Fill({ x: 4.0, y: 4.0, w: 20.0, h: 12.0 }, 0xFFFF0000U),
      // Offset stack moves a green block by (10, 0) DIP.
      @c.DrawOp::PushOffset(10.0, 0.0),
      @c.DrawOp::Fill({ x: 4.0, y: 20.0, w: 8.0, h: 8.0 }, 0xFF00FF00U),
      @c.DrawOp::PopOffset,
      // Clip limits the blue block to x < 32 DIP.
      @c.DrawOp::PushClip({ x: 0.0, y: 0.0, w: 32.0, h: 32.0 }),
      @c.DrawOp::Fill({ x: 24.0, y: 24.0, w: 24.0, h: 24.0 }, 0xFF0000FFU),
      @c.DrawOp::PopClip,
    ],
  )
  match stack.render_to_backbuffer(frame, 20L) {
    Err(e) => fail("render_to_backbuffer failed: " + e)
    Ok(_) => ()
  }
  let red = sample_dip(stack, 10.0, 10.0, scale, "red block")
  check_pixel_close(red, 0xFFFF0000U, 1, "red block")
  let green = sample_dip(stack, 14.0 + 4.0, 20.0 + 4.0, scale, "offset green")
  check_pixel_close(green, 0xFF00FF00U, 1, "offset green")
  let blue_inside = sample_dip(stack, 28.0, 28.0, scale, "clipped blue")
  check_pixel_close(blue_inside, 0xFF0000FFU, 1, "clipped blue")
  let clipped_outside = sample_dip(stack, 36.0, 28.0, scale, "clip outside")
  check_pixel_close(clipped_outside, 0xFF101010U, 1, "clip outside")
  let asymmetric_other = sample_dip(stack, 70.0, 60.0, scale, "untouched area")
  check_pixel_close(asymmetric_other, 0xFF101010U, 1, "untouched area")
  match stack.present(0) {
    Ok(_) => ()
    Err(e) => fail("present failed: " + e)
  }
  // Resize and verify fresh output at the new size.
  let new_w = win.width_px() / 2
  let new_h = win.height_px() / 2
  if new_w <= 0 || new_h <= 0 {
    fail("invalid resize target")
  }
  match stack.resize(new_w, new_h) {
    Ok(_) => ()
    Err(e) => fail("resize failed: " + e)
  }
  let resized = snapshot(
    2L,
    scale,
    [
      @c.DrawOp::Fill(
        { x: 0.0, y: 0.0, w: new_w.to_double() / scale, h: new_h.to_double() / scale },
        0xFFABCDEFU,
      ),
    ],
  )
  match stack.render_to_backbuffer(resized, 30L) {
    Err(e) => fail("resized render failed: " + e)
    Ok(stats) =>
      if stats.seq != 2L || stats.layout_us != 30L {
        fail("render_to_backbuffer did not preserve stats metadata")
      }
  }
  let resized_pixel = match stack.read_backbuffer_pixel(new_w / 2, new_h / 2) {
    Ok(p) => p
    Err(e) => fail("resized backbuffer read failed: " + e)
  }
  check_pixel_close(resized_pixel, 0xFFABCDEFU, 1, "resized clear")
  match stack.present(0) {
    Ok(_) => ()
    Err(e) => fail("resized present failed: " + e)
  }
  stack.close()
  win.close()
}

///|
test "text and texture: DirectWrite measure/draw, image upload, stale ids" {
  ignore(@win32_window.init_dpi_awareness())
  let win = open_hidden_window("Cairn runtime text texture test", 200.0, 160.0)
  let stack = must_stack(
    GraphicsStack::create(win.hwnd(), win.width_px(), win.height_px(), false),
    "texture stack create",
  )
  let scale = win.scale()
  let layout = match stack.measure_text("Hello 世界 😀", 18.0, 180.0) {
    Ok(l) => l
    Err(e) => fail("measure failed: " + e)
  }
  if layout.width <= 0.0 || layout.height <= 0.0 || layout.lines <= 0 {
    fail("expected positive text metrics for mixed text")
  }
  let wrap_layout = match
    stack.measure_text("Hello World Hello World", 16.0, 80.0) {
    Ok(l) => l
    Err(e) => fail("wrap measure failed: " + e)
  }
  if wrap_layout.lines < 2 {
    fail("expected wrapped text layout to have multiple lines")
  }
  let text_frame = snapshot(
    1L,
    scale,
    [
      @c.DrawOp::Fill(
        { x: 0.0, y: 0.0, w: stack.width_px().to_double() / scale, h: stack.height_px().to_double() / scale },
        0xFF000000U,
      ),
      @c.DrawOp::Text(
        "WWWW Hello 世界 😀",
        { x: 8.0, y: 8.0, w: 180.0, h: layout.height + 12.0 },
        20.0,
        0xFFFFFFFFU,
      ),
    ],
  )
  match stack.render_to_backbuffer(text_frame, 5L) {
    Err(e) => fail("text render failed: " + e)
    Ok(_) => ()
  }
  // Coarse sample of the text band must find bright glyph coverage.
  let mut bright = 0
  let band_w = stack.width_px() - 16
  let band_h = (layout.height * scale).to_int() + 16
  let mut y = 0
  while y < band_h {
    let mut x = 0
    while x < band_w {
      let px = 8 + x
      let py = 8 + y
      match stack.read_backbuffer_pixel(px, py) {
        Ok(v) => if ((v >> 16) & 0xFFU) > 128U { bright = bright + 1 }
        Err(_) => ()
      }
      x = x + 4
    }
    y = y + 4
  }
  if bright == 0 {
    fail("text draw produced no bright glyph pixels")
  }
  // Image texture with premultiplied 50% red and no background.
  let pixels = premultiplied_red_bytes(8, 8)
  let tex_id = match
    stack.create_texture(8, 8, @texture_pool.TextureFormat::BGRA8, pixels) {
    Ok(id) => id
    Err(e) => fail("create_texture failed: " + e)
  }
  if !stack.is_texture_valid(tex_id) {
    fail("created texture is not valid")
  }
  let image_frame = snapshot(
    2L,
    scale,
    [
      @c.DrawOp::Fill(
        { x: 0.0, y: 0.0, w: stack.width_px().to_double() / scale, h: stack.height_px().to_double() / scale },
        0x00000000U,
      ),
      @c.DrawOp::Image(tex_id, { x: 20.0, y: 20.0, w: 16.0, h: 16.0 }),
    ],
  )
  match stack.render_to_backbuffer(image_frame, 5L) {
    Err(e) => fail("image render failed: " + e)
    Ok(_) => ()
  }
  let image_pixel = sample_dip(stack, 28.0, 28.0, scale, "image pixel")
  check_pixel_close(image_pixel, 0x80800000U, 4, "semi-transparent image")
  // Release the texture; the old ResourceId must be rejected, not skipped.
  match stack.release_texture(tex_id) {
    Ok(_) => ()
    Err(e) => fail("release_texture failed: " + e)
  }
  if stack.is_texture_valid(tex_id) {
    fail("released texture still reports valid")
  }
  match stack.render_to_backbuffer(image_frame, 5L) {
    Ok(_) => fail("stale ResourceId was silently accepted")
    Err(e) =>
      if !e.to_lower().contains("invalid") && !e.to_lower().contains("handle") {
        fail("stale ResourceId error lacks handle context: " + e)
      }
  }
  stack.close()
  win.close()
}
///|
fn test_image_op(slot : Int32, generation : Int32) -> @c.DrawOp {
  @c.DrawOp::Image({ slot, generation, }, { x: 0.0, y: 0.0, w: 1.0, h: 1.0, })
}

///|
fn test_display_list(ops : Array[@c.DrawOp]) -> @c.DisplayList {
  { items: ops, }
}

///|
/// Brute-force reference matching the original first-appearance semantics.
fn reference_collect_image_ids(
  commands : @c.DisplayList,
) -> Array[@c.ResourceId] {
  let ids : Array[@c.ResourceId] = []
  for op in commands.items {
    match op {
      Image(id, _) => {
        let mut found = false
        for existing in ids {
          if existing.slot == id.slot && existing.generation == id.generation {
            found = true
          }
        }
        if !found {
          ids.push(id)
        }
      }
      _ => ()
    }
  }
  ids
}

///|
fn check_image_ids(
  actual : Array[@c.ResourceId],
  expected : Array[@c.ResourceId],
  context : String,
) -> Unit raise {
  if actual.length() != expected.length() {
    fail(
      "\{context}: expected \{expected.length()} ids, got \{actual.length()}",
    )
  }
  for i in 0..<expected.length() {
    let a = actual[i]
    let b = expected[i]
    if a.slot != b.slot || a.generation != b.generation {
      fail(
        "\{context}: id[\{i}] expected (slot=\{b.slot}, generation=\{b.generation}) got (slot=\{a.slot}, generation=\{a.generation})",
      )
    }
  }
}

///|
test "image id collection: duplicate same slot and generation" {
  let ops : Array[@c.DrawOp] = [
    test_image_op(1, 7),
    @c.DrawOp::Fill({ x: 0.0, y: 0.0, w: 4.0, h: 4.0, }, 0xFF000000U),
    test_image_op(1, 7),
    test_image_op(1, 7),
  ]
  let (ids, stats) = collect_image_ids_with_stats(test_display_list(ops))
  check_image_ids(
    ids,
    [({ slot: 1, generation: 7, } : @c.ResourceId)],
    "duplicate same id",
  )
  if stats.commands_scanned != 4 ||
    stats.image_ops != 3 ||
    stats.dedup_queries != 3 ||
    stats.key_insertions != 1 {
    fail(
      "duplicate same id stats: commands=\{stats.commands_scanned} image_ops=\{stats.image_ops} queries=\{stats.dedup_queries} inserts=\{stats.key_insertions}",
    )
  }
}

///|
test "image id collection: same slot with different generations are not merged" {
  let ops : Array[@c.DrawOp] = [
    test_image_op(3, 1),
    test_image_op(3, 2),
    test_image_op(3, 1),
    test_image_op(3, 2),
    test_image_op(3, 3),
  ]
  let (ids, stats) = collect_image_ids_with_stats(test_display_list(ops))
  check_image_ids(
    ids,
    [
      ({ slot: 3, generation: 1, } : @c.ResourceId),
      ({ slot: 3, generation: 2, } : @c.ResourceId),
      ({ slot: 3, generation: 3, } : @c.ResourceId),
    ],
    "same slot different generation",
  )
  if stats.image_ops != 5 ||
    stats.dedup_queries != 5 ||
    stats.key_insertions != 3 {
    fail(
      "same slot generation stats: image_ops=\{stats.image_ops} queries=\{stats.dedup_queries} inserts=\{stats.key_insertions}",
    )
  }
}

///|
test "image id collection: mixed slots preserve first appearance order" {
  let ops : Array[@c.DrawOp] = [
    test_image_op(4, 1),
    @c.DrawOp::PushOffset(2.0, 0.0),
    test_image_op(2, 1),
    test_image_op(4, 2),
    test_image_op(2, 1),
    test_image_op(4, 1),
    @c.DrawOp::PopOffset,
    test_image_op(7, 9),
    test_image_op(2, 2),
    test_image_op(7, 9),
  ]
  let (ids, stats) = collect_image_ids_with_stats(test_display_list(ops))
  check_image_ids(
    ids,
    [
      ({ slot: 4, generation: 1, } : @c.ResourceId),
      ({ slot: 2, generation: 1, } : @c.ResourceId),
      ({ slot: 4, generation: 2, } : @c.ResourceId),
      ({ slot: 7, generation: 9, } : @c.ResourceId),
      ({ slot: 2, generation: 2, } : @c.ResourceId),
    ],
    "mixed slots order",
  )
  if stats.commands_scanned != 10 ||
    stats.image_ops != 8 ||
    stats.key_insertions != 5 {
    fail(
      "mixed slot stats: commands=\{stats.commands_scanned} image_ops=\{stats.image_ops} inserts=\{stats.key_insertions}",
    )
  }
}

///|
test "image id collection: fixed-seed differential against brute-force reference" {
  let mut state = 0x12345678L
  let ops : Array[@c.DrawOp] = []
  // Slots 0..5 with generations 0..3 create heavy exact duplicates plus
  // same-slot/different-generation collisions.
  for i in 0..<600 {
    state = (state * 1103515245L + 12345L) & 0x7FFFFFFFL
    let pick = (state / 65536L).to_int()
    if i % 7 == 0 {
      ops.push(
        @c.DrawOp::Fill({ x: 0.0, y: 0.0, w: 1.0, h: 1.0, }, 0xFF000000U),
      )
    } else if i % 11 == 0 {
      ops.push(
        @c.DrawOp::Text(
          "x",
          { x: 0.0, y: 0.0, w: 8.0, h: 8.0, },
          12.0,
          0xFFFFFFFFU,
        ),
      )
    } else {
      ops.push(test_image_op(pick % 6, pick / 6 % 4))
    }
  }
  let list = test_display_list(ops)
  let (ids, stats) = collect_image_ids_with_stats(list)
  let reference = reference_collect_image_ids(list)
  check_image_ids(ids, reference, "differential reference")
  if stats.commands_scanned != ops.length() ||
    stats.dedup_queries != stats.image_ops ||
    stats.key_insertions != ids.length() {
    fail(
      "differential stats: commands=\{stats.commands_scanned}/\{ops.length()} image_ops=\{stats.image_ops} queries=\{stats.dedup_queries} inserts=\{stats.key_insertions} ids=\{ids.length()}",
    )
  }
  println(
    "IMAGE_ID_SCAN differential commands=\{stats.commands_scanned} image_ops=\{stats.image_ops} queries=\{stats.dedup_queries} distinct=\{stats.key_insertions}",
  )
}

///|
test "image id collection: scan work scales linearly over n, 2n, 4n" {
  let sizes : Array[Int32] = [500, 1000, 2000]
  let mut prev_queries = 0
  let mut prev_ops = 0
  let mut prev_inserts = 0
  for n in sizes {
    // Worst-case shape for the old per-op scan: distinct slots interleaved
    // with exact repeats, same-slot new generations, and non-image commands.
    let ops : Array[@c.DrawOp] = []
    for i in 0..<n {
      ops.push(test_image_op(i, 0))
      ops.push(test_image_op(i % 13, 1))
      ops.push(test_image_op(i, 0))
      ops.push(
        @c.DrawOp::Fill({ x: 0.0, y: 0.0, w: 1.0, h: 1.0, }, 0xFF000000U),
      )
    }
    let list = test_display_list(ops)
    let (ids, stats) = collect_image_ids_with_stats(list)
    let reference = reference_collect_image_ids(list)
    check_image_ids(ids, reference, "scale n=\{n}")
    let expected_image_ops = n * 3
    if stats.commands_scanned != ops.length() ||
      stats.image_ops != expected_image_ops ||
      stats.dedup_queries != expected_image_ops ||
      stats.key_insertions != ids.length() {
      fail(
        "scale n=\{n} stats: commands=\{stats.commands_scanned} image_ops=\{stats.image_ops} queries=\{stats.dedup_queries} inserts=\{stats.key_insertions} ids=\{ids.length()}",
      )
    }
    if prev_ops > 0 {
      if stats.image_ops != prev_ops * 2 ||
        stats.dedup_queries != prev_queries * 2 ||
        stats.key_insertions < prev_inserts {
        fail(
          "scale work is not linear: ops \{prev_ops}->\{stats.image_ops} queries \{prev_queries}->\{stats.dedup_queries}",
        )
      }
    }
    // Queries per image operation must stay exactly one regardless of n.
    if stats.dedup_queries != stats.image_ops {
      fail("scale n=\{n}: queries per image op exceeded one")
    }
    println(
      "IMAGE_ID_SCALE n=\{n} commands=\{stats.commands_scanned} image_ops=\{stats.image_ops} queries=\{stats.dedup_queries} distinct=\{stats.key_insertions}",
    )
    prev_queries = stats.dedup_queries
    prev_ops = stats.image_ops
    prev_inserts = stats.key_insertions
  }
}
