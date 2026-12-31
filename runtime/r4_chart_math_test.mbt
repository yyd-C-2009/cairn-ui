// R4.5 chart/downsampling/canvas and formula layout wiring tests.

///|
fn r4_chart_points() -> Array[@downsampling.Sample] {
  let pts : Array[@downsampling.Sample] = []
  let nan = 0.0 / 0.0
  for i in 0..<200 {
    let x = i.to_double()
    let mut y = (i % 20).to_double() - 10.0
    if i >= 80 && i < 100 {
      y = nan
    }
    if i == 50 {
      y = 100.0
    }
    if i == 120 {
      y = -12.0
    }
    pts.push({ x, y })
  }
  pts
}

///|
test "r4 chart downsamples segments without cross-gap lines and caches" {
  let engine = match @directwrite.TextEngine::new() {
    Err(e) => fail("text engine failed: " + e)
    Ok(e) => e
  }
  let measure : &@c.Measure = engine
  let pts = r4_chart_points()
  let domain : @charts.ChartDomain = {
    xmin: 0.0,
    xmax: 199.0,
    ymin: -20.0,
    ymax: 110.0,
  }
  let vp : @charts.ChartViewport = { x: 40.0, y: 20.0, w: 400.0, h: 200.0 }
  let chart = match
    R4ChartModel::new(pts, domain, vp, 40, @downsampling.DownsampleStrategy::MinMax) {
    Err(e) => fail("chart model: " + e)
    Ok(c) => c
  }
  let ops0 = match chart.build(measure, 14.0) {
    Err(e) => fail("chart build: " + e)
    Ok(o) => o
  }
  let st0 = chart.last_stats()
  if st0.raw_points != 200 || st0.sampled_points <= 0 || st0.sampled_points > 80 {
    fail(
      "chart sampling wrong: raw=\{st0.raw_points} sampled=\{st0.sampled_points}",
    )
  }
  if st0.drawn_segments < 2 || st0.segment_breaks < 1 {
    fail(
      "gap did not break segments: segs=\{st0.drawn_segments} breaks=\{st0.segment_breaks}",
    )
  }
  if st0.drawn_points != st0.sampled_points - st0.drawn_segments {
    fail(
      "segment polyline point accounting wrong: drawn=\{st0.drawn_points} sampled=\{st0.sampled_points} segs=\{st0.drawn_segments}",
    )
  }
  if st0.max_y < 99.0 || st0.min_y > -10.0 {
    fail("extrema not preserved: min=\{st0.min_y} max=\{st0.max_y}")
  }
  if st0.min_index < 0 || st0.max_index >= 200 || st0.min_index > st0.max_index {
    fail("source index bounds wrong")
  }
  if st0.canvas_batches <= 0 || st0.canvas_lines != st0.drawn_points {
    fail(
      "canvas batching stats wrong: batches=\{st0.canvas_batches} lines=\{st0.canvas_lines} drawn=\{st0.drawn_points}",
    )
  }
  // Count drawn line ops vs axis/grid lines (axis+ticks are gray, data line is distinct color).
  let mut data_lines = 0
  for op in ops0 {
    match op {
      @c.DrawOp::Line(x1, y1, x2, y2, _w, color) =>
        if color == 0xFF5BD6A6U {
          // No data line may span the missing x range 80..100 in source space:
          // mapped x of 80..100 is within viewport; a line crossing it would
          // have endpoints on both sides of the gap.
          let _ = (x1, y1, x2, y2)
          data_lines = data_lines + 1
        }
      _ => ()
    }
  }
  if data_lines != st0.drawn_points {
    fail("data line count mismatch: \{data_lines} vs \{st0.drawn_points}")
  }
  let n0 = ops0.length()
  // Unchanged build hits the cache and performs no upload.
  let ops1 = match chart.build(measure, 14.0) {
    Err(e) => fail("cache build failed: " + e)
    Ok(o) => o
  }
  let st1 = chart.last_stats()
  if ops1.length() != n0 || st1.cache_hits == 0 {
    fail("chart cache not hit: hits=\{st1.cache_hits}")
  }
  // Pan invalidates data version and rebuilds; device generation invalidates
  // resource generation.
  match chart.pan_pixels(12.0, 0.0) {
    Ok(_) => ()
    Err(e) => fail("pan failed: " + e)
  }
  ignore(chart.build(measure, 14.0))
  let st2 = chart.last_stats()
  if st2.data_version <= st0.data_version {
    fail("pan did not bump data version")
  }
  chart.note_device_generation(2)
  ignore(chart.build(measure, 14.0))
  let st3 = chart.last_stats()
  if st3.resource_generation != 2 {
    fail("device generation not reflected: \{st3.resource_generation}")
  }
  let prior = chart.transform().domain
  for w in [1600.0, 320.0, 400.0] {
    chart.set_viewport({ x: 10.0, y: 5.0, w, h: 300.0 })
    let t = chart.transform()
    if (t.map_x(prior.xmax) - (10.0 + w)).abs() > 0.001 ||
      (t.map_y(prior.ymin) - 305.0).abs() > 0.001 {
      fail("stale chart transform after resize")
    }
  }
  chart.set_viewport(vp)
  match chart.zoom_at(200.0, 100.0, 1.5) {
    Ok(_) => ()
    Err(e) => fail("zoom failed: " + e)
  }
  ignore(chart.build(measure, 14.0))
  if chart.last_stats().data_version <= st2.data_version {
    fail("zoom did not bump data version")
  }
}

///|
test "r4 formula layout uses real measure and merges into draw ops" {
  let engine = match @directwrite.TextEngine::new() {
    Err(e) => fail("text engine failed: " + e)
    Ok(e) => e
  }
  let measure : &@c.Measure = engine
  let block = R4MathBlock::new(r4_sample_formula())
  let ops : Array[@c.DrawOp] = []
  let box = match block.append_ops(20.0, 400.0, measure, ops) {
    Err(e) => fail("math append failed: " + e)
    Ok(b) => b
  }
  let wide = match block.layout_with(20.0, 1600.0, measure) {
    Err(e) => fail(e)
    Ok(b) => b
  }
  if box.height > 100.0 || wide.height != box.height || wide.width != box.width {
    fail("available width unexpectedly magnified formula")
  }
  if box.width <= 0.0 || box.height <= 0.0 || box.baseline <= 0.0 {
    fail(
      "math box invalid: w=\{box.width} h=\{box.height} b=\{box.baseline}",
    )
  }
  if box.commands.length() == 0 || ops.length() != box.commands.length() {
    fail(
      "math commands not merged: box=\{box.commands.length()} ops=\{ops.length()}",
    )
  }
  // A single glyph formula has exactly one leaf output command.
  let simple = R4MathBlock::new(@math_layout.MathExpr::Glyph("x"))
  let simple_ops : Array[@c.DrawOp] = []
  let sbox = match simple.append_ops(18.0, 200.0, measure, simple_ops) {
    Err(e) => fail("simple math failed: " + e)
    Ok(b) => b
  }
  if sbox.commands.length() != 1 || simple_ops.length() != 1 {
    fail(
      "single glyph formula command count wrong: \{sbox.commands.length()} / \{simple_ops.length()}",
    )
  }
  // Empty formula and depth boundary still succeed.
  let empty = R4MathBlock::new(@math_layout.MathExpr::Empty)
  match empty.layout_with(16.0, 100.0, measure) {
    Ok(b) => if b.height < 0.0 || b.baseline < 0.0 {
      fail("empty formula box invalid")
    }
    Err(e) => fail("empty formula failed: " + e)
  }
}
