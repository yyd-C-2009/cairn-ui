// Independent tests for C08 charts with fixed point columns and mock measure.

///|
fn pt(x : Double, y : Double) -> ChartPoint {
  { x, y }
}

///|
fn vp() -> ChartViewport {
  { x: 10.0, y: 20.0, w: 200.0, h: 100.0 }
}

///|
test "domain, mapping, inverse and non-finite/empty handling" {
  let empty = domain_from_points([pt(0.0 / 0.0, 1.0), pt(1.0, 1.0 / 0.0)])
  if empty is Some(_) {
    fail("non-finite points produced a domain")
  }
  let domain = match domain_from_points([pt(-2.0, 5.0), pt(3.0, -1.0), pt(1.0, 2.0)]) {
    Some(d) => d
    None => fail("valid points produced no domain")
  }
  if domain.xmin != -2.0 || domain.xmax != 3.0 || domain.ymin != -1.0 ||
    domain.ymax != 5.0 {
    fail("domain bounds wrong")
  }
  let t = match ChartTransform::new(domain, vp()) {
    Ok(v) => v
    Err(e) => fail("transform create failed: " + e)
  }
  // Negative x maps inside viewport and inverse roundtrips.
  let px = t.map_x(-2.0)
  let py = t.map_y(5.0)
  if (px - 10.0).abs() > 0.0001 || (py - 20.0).abs() > 0.0001 {
    fail("corner mapping wrong")
  }
  if (t.inverse_x(t.map_x(1.3)) - 1.3).abs() > 1.0e-9 ||
    (t.inverse_y(t.map_y(-0.4)) + 0.4).abs() > 1.0e-9 {
    fail("inverse roundtrip error")
  }
  // Constant domain expands, not collapses.
  let constant = match domain_from_points([pt(7.0, -3.0)]) {
    Some(d) => d
    None => fail("constant domain missing")
  }
  let ct = match ChartTransform::new(constant, vp()) {
    Ok(v) => v
    Err(e) => fail("constant transform failed: " + e)
  }
  let cx = ct.map_x(7.0)
  if cx <= 10.0 || cx >= 210.0 || !@c.r3_is_finite(cx) {
    fail("constant domain anchor mapping wrong: \{cx}")
  }
  if (ct.inverse_x(cx) - 7.0).abs() > 1.0e-6 {
    fail("constant domain inverse drift")
  }
  // Tiny span still invertible.
  let tiny = match domain_from_points([pt(1.0, 2.0), pt(1.0 + 1.0e-12, 2.0)]) {
    Some(d) => d
    None => fail("tiny domain missing")
  }
  let tt = match ChartTransform::new(tiny, vp()) {
    Ok(v) => v
    Err(_) => fail("tiny transform failed")
  }
  if !@c.r3_is_finite(tt.map_x(1.0 + 1.0e-12)) {
    fail("tiny span produced non-finite pixel")
  }
  let mapped = map_points(tt, [pt(1.0, 2.0), pt(0.0 / 0.0, 2.0), pt(1.0 + 1.0e-12, 2.0)])
  if mapped.length() != 2 {
    fail("missing points were not skipped")
  }
}

///|
test "zoom anchor stays fixed and pan roundtrips" {
  let t = match
    ChartTransform::new(
      { xmin: -10.0, xmax: 10.0, ymin: -5.0, ymax: 5.0 },
      vp(),
    ) {
    Ok(v) => v
    Err(e) => fail("transform failed: " + e)
  }
  let anchor_x = 77.5
  let anchor_y = 63.0
  let before_x = t.inverse_x(anchor_x)
  let before_y = t.inverse_y(anchor_y)
  let zoomed = match t.zoom_at(2.5, anchor_x, anchor_y) {
    Ok(z) => z
    Err(e) => fail("zoom failed: " + e)
  }
  if (zoomed.map_x(before_x) - anchor_x).abs() > 0.0001 ||
    (zoomed.map_y(before_y) - anchor_y).abs() > 0.0001 {
    fail("zoom anchor drifted")
  }
  // Invalid zoom factors rejected.
  match t.zoom_at(0.0, anchor_x, anchor_y) {
    Err(_) => ()
    Ok(_) => fail("zero zoom factor accepted")
  }
  // Pan by dx then reverse by -dx should restore domain within tolerance.
  let panned = match zoomed.pan_pixels(25.0, -10.0) {
    Ok(p) => p
    Err(e) => fail("pan failed: " + e)
  }
  let back = match panned.pan_pixels(-25.0, 10.0) {
    Ok(p) => p
    Err(_) => fail("pan back failed")
  }
  if (back.domain.xmin - zoomed.domain.xmin).abs() > 1.0e-6 ||
    (back.domain.ymax - zoomed.domain.ymax).abs() > 1.0e-6 {
    fail("pan roundtrip drift")
  }
}

///|
test "ticks avoid overlapping labels using measured text" {
  let t = match
    ChartTransform::new(
      { xmin: -2.0, xmax: 8.0, ymin: 0.0, ymax: 10.0 },
      vp(),
    ) {
    Ok(v) => v
    Err(_) => fail("transform failed")
  }
  let fm = @mocks.FixedMeasure::default()
  let measure : &@c.Measure = fm
  let ticks = compute_ticks(t, true, 6, measure, 16.0)
  if ticks.length() == 0 {
    fail("no ticks generated")
  }
  // Labels that are visible must be monotonically increasing by width+gap.
  let mut last_end = -1.0e9
  let mut visible = 0
  for tick in ticks {
    if tick.label_visible {
      visible = visible + 1
      let w = measure.measure(tick.label, 16.0, 0.0).width
      if tick.pixel < last_end {
        fail("overlapping tick labels kept visible")
      }
      last_end = tick.pixel + w + 4.0
      if tick.pixel < t.viewport.x - 0.001 ||
        tick.pixel > t.viewport.x + t.viewport.w + 0.001 {
        fail("visible tick outside viewport")
      }
    }
  }
  if visible == 0 {
    fail("all tick labels hidden")
  }
  let yticks = compute_ticks(t, false, 4, measure, 16.0)
  if yticks.length() == 0 {
    fail("no y ticks generated")
  }
}
