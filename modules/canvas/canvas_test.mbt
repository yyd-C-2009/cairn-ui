// Independent tests for D04 canvas batching, clipping, transform and resource
// generation using a simulated device (native GPU test listed as R4 gap).

///|
fn pt_c(x : Double, y : Double, c : UInt32) -> CanvasPoint {
  { x, y, color: c, }
}

///|
test "point and line batching, limits, clip and transform" {
  let canvas = match
    Canvas::new({ max_points_per_batch: 2, max_lines_per_batch: 1, }) {
    Ok(c) => c
    Err(e) => fail("canvas create failed: " + e)
  }
  match canvas.set_transform(2.0, 10.0, 5.0) {
    Ok(_) => ()
    Err(e) => fail("transform failed: " + e)
  }
  ignore(canvas.set_clip(Some({ x: 0.0, y: 0.0, w: 100.0, h: 100.0, })))
  let pts = [
    pt_c(0.0, 0.0, 1U),
    pt_c(1.0, 1.0, 2U),
    pt_c(2.0, 2.0, 3U),
    pt_c(100.0, 100.0, 4U),
  ]
  let lines : Array[CanvasLine] = [
    { x1: 0.0, y1: 0.0, x2: 10.0, y2: 10.0, width: 1.0, color: 1U, group: 1, },
    { x1: 1.0, y1: 1.0, x2: 5.0, y2: 5.0, width: 2.0, color: 2U, group: 2, },
  ]
  let (cmds, stats) = match canvas.build_commands(pts, lines, 1) {
    Ok(v) => v
    Err(e) => fail("build failed: " + e)
  }
  if stats.empty_batches != 0 || stats.points != 3 || stats.lines != 2 {
    fail("canvas stats wrong: pts=\{stats.points} lines=\{stats.lines}")
  }
  if stats.batches != 4 {
    // 2 point batches (2+1) + 2 line batches (1+1)
    fail("batch count wrong: \{stats.batches}")
  }
  let mut clip_ok = false
  match cmds[0] {
    SetClip(r) =>
      if r.x == 0.0 && r.y == 0.0 && r.w == 100.0 && r.h == 100.0 {
        clip_ok = true
      }
    _ => ()
  }
  if !clip_ok {
    fail("clip command missing/wrong")
  }
  // Check transformed point values inside first point batch.
  let mut checked = false
  for cmd in cmds {
    match cmd {
      DrawPoints(batch) =>
        if batch.length() > 0 && batch[0].x == 10.0 && batch[0].y == 5.0 {
          checked = true
        }
      _ => ()
    }
  }
  if !checked {
    fail("transform not applied to points")
  }
  // Empty input produces no point/line batch commands.
  let (empty_cmds, empty_stats) = match canvas.build_commands([], [], 1) {
    Ok(v) => v
    Err(_) => fail("empty build failed")
  }
  if empty_stats.batches != 0 || empty_cmds.length() != 1 {
    fail("empty batches should only contain clip")
  }
}

///|
test "resource generation invalidation, upload count and hit test" {
  let canvas = match Canvas::new(CanvasBatchConfig::default()) {
    Ok(c) => c
    Err(_) => fail("create failed")
  }
  let pts = [pt_c(1.0, 1.0, 7U)]
  match canvas.build_commands(pts, [], 1) {
    Ok((_, st)) =>
      if st.uploads != 1 || st.resource_generation != 1 {
        fail("first upload count wrong")
      }
    Err(_) => fail("first build failed")
  }
  // Old generation rejected after device loss.
  let gen2 = canvas.invalidate_resources(true)
  if gen2 != 2 {
    fail("generation did not advance")
  }
  match canvas.build_commands(pts, [], 1) {
    Err(_) => ()
    Ok(_) => fail("stale resource generation accepted")
  }
  match canvas.build_commands(pts, [], 2) {
    Ok((_, st)) =>
      if st.resource_generation != 2 ||
        st.rejected_stale != 1 ||
        st.uploads != 1 {
        fail(
          "post-rebuild stats wrong: gen=\{st.resource_generation} stale=\{st.rejected_stale} up=\{st.uploads}",
        )
      }
    Err(e) => fail("post-rebuild build failed: " + e)
  }
  // Hit test uses transformed coordinates.
  ignore(canvas.set_transform(2.0, 0.0, 0.0))
  let p = pt_c(2.0, 3.0, 1U)
  let xf = canvas.transform()
  if !Canvas::hit_point(xf, p, 4.0, 6.0, 0.5) ||
    Canvas::hit_point(xf, p, 2.0, 3.0, 0.5) {
    fail("transformed hit test wrong")
  }
}
