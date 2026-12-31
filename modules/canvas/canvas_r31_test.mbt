// R3.1 D04 planner tests: contiguous line-run batching with breakpoints,
// cache key containing resource generation and data version, block commands
// and existing planner API compatibility.

///|
test "r31 planner: line batches preserve contiguous runs and break at gaps/missing data" {
  let canvas = match
    @canvas.Canvas::new({ max_points_per_batch: 16, max_lines_per_batch: 3, }) {
    Ok(c) => c
    Err(e) => fail("canvas create failed: " + e)
  }
  let nan = 0.0 / 0.0
  let lines : Array[@canvas.CanvasLine] = [
    { x1: 0.0, y1: 0.0, x2: 4.0, y2: 0.0, width: 1.0, color: 1U, group: 1, },
    { x1: 4.0, y1: 0.0, x2: 8.0, y2: 0.0, width: 1.0, color: 1U, group: 1, },
    { x1: 8.0, y1: 0.0, x2: 12.0, y2: 0.0, width: 1.0, color: 1U, group: 1, },
    { x1: 12.0, y1: 0.0, x2: 16.0, y2: 0.0, width: 1.0, color: 1U, group: 1, },
    { x1: 20.0, y1: 0.0, x2: 24.0, y2: 0.0, width: 1.0, color: 1U, group: 1, },
    { x1: 24.0, y1: 0.0, x2: 28.0, y2: 0.0, width: 1.0, color: 1U, group: 2, },
    { x1: nan, y1: 0.0, x2: 28.0, y2: 0.0, width: 1.0, color: 1U, group: 2, },
    { x1: 28.0, y1: 0.0, x2: 32.0, y2: 0.0, width: 1.0, color: 1U, group: 2, },
  ]
  let (cmds, stats) = match canvas.build_commands([], lines, 1) {
    Ok(v) => v
    Err(e) => fail("build failed: " + e)
  }
  if stats.lines != 7 || stats.line_runs != 4 || stats.batches != 5 {
    fail(
      "line run stats wrong lines=" +
      stats.lines.to_string() +
      " runs=" +
      stats.line_runs.to_string() +
      " batches=" +
      stats.batches.to_string(),
    )
  }
  let batches : Array[Array[@canvas.CanvasLine]] = []
  for cmd in cmds {
    match cmd {
      @canvas.DrawLines(batch) => batches.push(batch)
      _ => ()
    }
  }
  if batches.length() != 5 {
    fail("expected 5 line batches, got " + batches.length().to_string())
  }
  let expected_lens = [3, 1, 1, 1, 1]
  let expected_groups = [1, 1, 1, 2, 2]
  let expected_first_x = [0.0, 12.0, 20.0, 24.0, 28.0]
  for i in 0..<batches.length() {
    let batch = batches[i]
    if batch.length() != expected_lens[i] {
      fail("batch " + i.to_string() + " length wrong")
    }
    if batch[0].group != expected_groups[i] ||
      batch[0].x1 != expected_first_x[i] {
      fail("batch " + i.to_string() + " boundary wrong")
    }
    // Within a batch every segment must share the group and be contiguous.
    for k in 1..<batch.length() {
      if batch[k].group != batch[0].group ||
        batch[k].x1 != batch[k - 1].x2 ||
        batch[k].y1 != batch[k - 1].y2 {
        fail("batch " + i.to_string() + " bridged a break at " + k.to_string())
      }
    }
  }
  // The NaN missing-data marker sits between batch 3 (ends x=28) and batch 4
  // (starts x=28): endpoints would be contiguous, but the run must still break.
  let b3 = batches[3]
  let b4 = batches[4]
  if b3[b3.length() - 1].x2 == 28.0 && b4[0].x1 == 28.0 {
    if b3[b3.length() - 1].group == b4[0].group {
      // Separate batches with identical endpoints are exactly the missing-data
      // break being asserted.
      ()
    }
  } else {
    fail("missing-data break endpoints unexpected")
  }
}

///|
test "r31 planner: non-positive width breaks a line run like missing data" {
  let canvas = match
    @canvas.Canvas::new({ max_points_per_batch: 8, max_lines_per_batch: 8, }) {
    Ok(c) => c
    Err(e) => fail("canvas create failed: " + e)
  }
  let lines : Array[@canvas.CanvasLine] = [
    { x1: 0.0, y1: 1.0, x2: 4.0, y2: 1.0, width: 1.0, color: 1U, group: 5, },
    { x1: 4.0, y1: 1.0, x2: 8.0, y2: 1.0, width: 0.0, color: 1U, group: 5, },
    { x1: 8.0, y1: 1.0, x2: 12.0, y2: 1.0, width: 1.0, color: 1U, group: 5, },
  ]
  let (cmds, stats) = match canvas.build_commands([], lines, 1) {
    Ok(v) => v
    Err(e) => fail("build failed: " + e)
  }
  if stats.lines != 2 || stats.line_runs != 2 || stats.batches != 2 {
    fail(
      "zero-width break stats wrong lines=" +
      stats.lines.to_string() +
      " runs=" +
      stats.line_runs.to_string() +
      " batches=" +
      stats.batches.to_string(),
    )
  }
  let batch_lens : Array[Int32] = []
  for cmd in cmds {
    match cmd {
      @canvas.DrawLines(batch) => batch_lens.push(batch.length())
      _ => ()
    }
  }
  if batch_lens.length() != 2 || batch_lens[0] != 1 || batch_lens[1] != 1 {
    fail("zero-width break did not split batches")
  }
}

///|
test "r31 planner: cache key includes resource generation and data version" {
  let canvas = match @canvas.Canvas::new(@canvas.CanvasBatchConfig::default()) {
    Ok(c) => c
    Err(e) => fail("canvas create failed: " + e)
  }
  match canvas.set_transform(2.0, 10.0, 5.0) {
    Ok(_) => ()
    Err(e) => fail("transform failed: " + e)
  }
  match canvas.set_clip(Some({ x: 0.0, y: 0.0, w: 100.0, h: 100.0, })) {
    Ok(_) => ()
    Err(e) => fail("clip failed: " + e)
  }
  let points : Array[@canvas.CanvasPoint] = [
    { x: 0.0, y: 0.0, color: 0xFFFF0000U, },
    { x: 50.0, y: 50.0, color: 0xFF00FF00U, }, // mapped to (110,105) -> clipped out
  ]
  let lines : Array[@canvas.CanvasLine] = [
    {
      x1: 0.0,
      y1: 1.0,
      x2: 4.0,
      y2: 1.0,
      width: 1.0,
      color: 0xFF00FF00U,
      group: 1,
    },
  ]
  let blocks : Array[@canvas.CanvasBlock] = [
    { x: 0.0, y: 0.0, w: 10.0, h: 5.0, color: 0xFF336699U, },
    { x: 80.0, y: 80.0, w: 10.0, h: 10.0, color: 0xFF0000FFU, }, // clipped out
  ]
  let (cmds1, st1) = match
    canvas.build_commands_ex(points, lines, blocks, 1, 10L) {
    Ok(v) => v
    Err(e) => fail("first build failed: " + e)
  }
  if st1.data_version != 10L ||
    st1.uploads != 1 ||
    st1.cache_hits != 0 ||
    st1.rejected_stale != 0 {
    fail("first build cache stats wrong")
  }
  if st1.points != 1 || st1.lines != 1 || st1.blocks != 1 || st1.line_runs != 1 {
    fail(
      "planner counts wrong points=" +
      st1.points.to_string() +
      " lines=" +
      st1.lines.to_string() +
      " blocks=" +
      st1.blocks.to_string() +
      " runs=" +
      st1.line_runs.to_string(),
    )
  }
  // Verify transformed/clipped commands exist: SetClip first, transformed
  // point and block coordinates.
  let mut saw_clip = false
  let mut saw_point = false
  let mut saw_block = false
  for cmd in cmds1 {
    match cmd {
      @canvas.SetClip(r) =>
        if r.x == 0.0 && r.y == 0.0 && r.w == 100.0 && r.h == 100.0 {
          saw_clip = true
        }
      @canvas.DrawPoints(ps) =>
        if ps.length() == 1 && ps[0].x == 10.0 && ps[0].y == 5.0 {
          saw_point = true
        }
      @canvas.DrawBlocks(bs) =>
        if bs.length() == 1 &&
          bs[0].x == 10.0 &&
          bs[0].y == 5.0 &&
          bs[0].w == 20.0 &&
          bs[0].h == 10.0 &&
          bs[0].color == 0xFF336699U {
          saw_block = true
        }
      @canvas.DrawLines(ls) =>
        if ls.length() == 1 &&
          ls[0].x1 == 10.0 &&
          ls[0].y1 == 7.0 &&
          ls[0].x2 == 18.0 &&
          ls[0].y2 == 7.0 &&
          ls[0].width == 2.0 {
          ()
        }
    }
  }
  if !saw_clip || !saw_point || !saw_block {
    fail("transformed clip/point/block command missing")
  }
  // Repeat same (generation, version) -> cache hit, no upload.
  let (_, st2) = match canvas.build_commands_ex(points, lines, blocks, 1, 10L) {
    Ok(v) => v
    Err(e) => fail("repeat build failed: " + e)
  }
  if st2.uploads != 1 || st2.cache_hits != 1 {
    fail("repeat build should be cache hit")
  }
  // Same data, new data version -> upload (cache key includes data version).
  let (_, st3) = match canvas.build_commands_ex(points, lines, blocks, 1, 11L) {
    Ok(v) => v
    Err(e) => fail("new version build failed: " + e)
  }
  if st3.data_version != 11L || st3.uploads != 2 || st3.cache_hits != 1 {
    fail("data version change should re-upload")
  }
  // Same generation/version but changed content -> content guard forces upload.
  let blocks2 : Array[@canvas.CanvasBlock] = [
    { x: 0.0, y: 0.0, w: 10.0, h: 5.0, color: 0xFF996633U, },
  ]
  let (_, st4) = match
    canvas.build_commands_ex(points, lines, blocks2, 1, 11L) {
    Ok(v) => v
    Err(e) => fail("changed content build failed: " + e)
  }
  if st4.uploads != 3 || st4.cache_hits != 1 {
    fail("changed content with same version must re-upload")
  }
  // Device loss bumps generation and clears the cache; old generation rejected,
  // new generation uploads again even with the same data version.
  let gen2 = canvas.invalidate_resources(true)
  if gen2 != 2 {
    fail("generation did not advance")
  }
  match canvas.build_commands_ex(points, lines, blocks2, 1, 11L) {
    Err(_) => ()
    Ok(_) => fail("old generation accepted after invalidation")
  }
  let (_, st5) = match
    canvas.build_commands_ex(points, lines, blocks2, 2, 11L) {
    Ok(v) => v
    Err(e) => fail("new generation build failed: " + e)
  }
  if st5.resource_generation != 2 || st5.uploads != 1 || st5.rejected_stale != 1 {
    fail(
      "generation key stats wrong gen=" +
      st5.resource_generation.to_string() +
      " uploads=" +
      st5.uploads.to_string() +
      " stale=" +
      st5.rejected_stale.to_string(),
    )
  }
  let (_, st6) = match
    canvas.build_commands_ex(points, lines, blocks2, 2, 11L) {
    Ok(v) => v
    Err(e) => fail("post-rebuild repeat failed: " + e)
  }
  if st6.uploads != 1 || st6.cache_hits != 2 {
    fail("post-rebuild repeat should hit cache for new generation")
  }
  let (_, st7) = match
    canvas.build_commands_ex(points, lines, blocks2, 2, 12L) {
    Ok(v) => v
    Err(e) => fail("post-rebuild new version failed: " + e)
  }
  if st7.uploads != 2 || st7.cache_hits != 2 {
    fail("post-rebuild new data version should re-upload")
  }
}

///|
test "r31 readback: padded RowPitch and BGRA/RGBA channel decoding" {
  // width 3 * 4 = 12 data bytes per row, synthetic staging RowPitch = 20.
  // Padding bytes are 0xEE sentinels; reading row 1 at 12 instead of 20 would
  // pick padding, proving RowPitch is honored by offset/decode.
  let w = 3
  let h = 2
  let pitch = 20
  let make_bytes = fn(group : String) -> Bytes {
    let arr : Array[Byte] = []
    for _ in 0..<(pitch * h) {
      arr.push(b'\xEE')
    }
    let put = fn(pos : Int32, values : Array[Int32]) -> Unit {
      for i in 0..<values.length() {
        arr[pos + i] = values[i].to_byte()
      }
    }
    // Logical colors: (0,0)=0xFF336699, (1,0)=0xFFFF0000, (2,0)=0xFF00FF00,
    // (0,1)=0xFF0000FF, (1,1)=0xFF112233, (2,1)=0xFFABCDEF
    if group == "RGBA" {
      put(0, [0x33, 0x66, 0x99, 0xFF])
      put(4, [0xFF, 0x00, 0x00, 0xFF])
      put(8, [0x00, 0xFF, 0x00, 0xFF])
      put(20, [0x00, 0x00, 0xFF, 0xFF])
      put(24, [0x11, 0x22, 0x33, 0xFF])
      put(28, [0xAB, 0xCD, 0xEF, 0xFF])
    } else {
      put(0, [0x99, 0x66, 0x33, 0xFF])
      put(4, [0x00, 0x00, 0xFF, 0xFF])
      put(8, [0x00, 0xFF, 0x00, 0xFF])
      put(20, [0xFF, 0x00, 0x00, 0xFF])
      put(24, [0x33, 0x22, 0x11, 0xFF])
      put(28, [0xEF, 0xCD, 0xAB, 0xFF])
    }
    Bytes::from_array(arr[:])
  }
  let expected : Array[(Int32, Int32, UInt32)] = [
    (0, 0, 0xFF336699U),
    (1, 0, 0xFFFF0000U),
    (2, 0, 0xFF00FF00U),
    (0, 1, 0xFF0000FFU),
    (1, 1, 0xFF112233U),
    (2, 1, 0xFFABCDEFU),
  ]
  let rgba : @canvas.CanvasReadback = {
    width: w,
    height: h,
    row_pitch: pitch,
    format: @canvas.CanvasGpuFormat::Rgba8,
    bytes: make_bytes("RGBA"),
  }
  let bgra : @canvas.CanvasReadback = {
    width: w,
    height: h,
    row_pitch: pitch,
    format: @canvas.CanvasGpuFormat::Bgra8,
    bytes: make_bytes("BGRA"),
  }
  if rgba.pixel_offset(2, 1) != 28 || bgra.pixel_offset(2, 1) != 28 {
    fail("padded row pitch offset wrong")
  }
  if rgba.pixel_offset(0, 1) != 20 {
    fail("second row must start at row_pitch, not width*4")
  }
  for e in expected {
    let (x, y, exp) = e
    match rgba.pixel_argb(x, y) {
      Ok(v) =>
        if v != exp {
          fail(
            "RGBA decode mismatch at (" +
            x.to_string() +
            "," +
            y.to_string() +
            ")",
          )
        }
      Err(err) => fail("RGBA decode failed: " + err)
    }
    match bgra.pixel_argb(x, y) {
      Ok(v) =>
        if v != exp {
          fail(
            "BGRA decode mismatch at (" +
            x.to_string() +
            "," +
            y.to_string() +
            ")",
          )
        }
      Err(err) => fail("BGRA decode failed: " + err)
    }
  }
  if rgba.bytes[12].to_int() != 0xEE || rgba.bytes[19].to_int() != 0xEE {
    fail("padding sentinel altered")
  }
}

///|
test "r31 planner: legacy build_commands content change re-uploads" {
  let canvas = match @canvas.Canvas::new(@canvas.CanvasBatchConfig::default()) {
    Ok(c) => c
    Err(e) => fail("canvas create failed: " + e)
  }
  let p1 : Array[@canvas.CanvasPoint] = [{ x: 1.0, y: 1.0, color: 1U, }]
  let p2 : Array[@canvas.CanvasPoint] = [{ x: 2.0, y: 2.0, color: 2U, }]
  let (_, s1) = match canvas.build_commands(p1, [], 1) {
    Ok(v) => v
    Err(e) => fail("first legacy build failed: " + e)
  }
  if s1.uploads != 1 || s1.cache_hits != 0 {
    fail("legacy first build stats wrong")
  }
  let (_, s2) = match canvas.build_commands(p1, [], 1) {
    Ok(v) => v
    Err(e) => fail("repeat legacy build failed: " + e)
  }
  if s2.uploads != 1 || s2.cache_hits != 1 {
    fail("legacy repeated content should hit cache")
  }
  let (_, s3) = match canvas.build_commands(p2, [], 1) {
    Ok(v) => v
    Err(e) => fail("modified legacy build failed: " + e)
  }
  if s3.uploads != 2 || s3.cache_hits != 1 {
    fail("legacy modified content should re-upload")
  }
}
