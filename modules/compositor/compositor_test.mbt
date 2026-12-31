// Independent tests for D05 compositor reuse plans and offscreen parity.

///|
fn comp_layer(color : UInt32) -> Layer {
  {
    id: 1,
    x: 0.0,
    y: 0.0,
    w: 8.0,
    h: 8.0,
    color,
    alpha: 1.0,
    scale: 1.0,
    generation: 1,
    children: [],
  }
}

///|
test "scroll reuse plans: reverse, fractional, scale, eviction and generation" {
  let pool = match MockTexturePool::new(2, 1) {
    Ok(p) => p
    Err(e) => fail("pool create failed: " + e)
  }
  let layer = comp_layer(0xFF112233U)
  let p1 = plan_scroll(layer, 0.0, 0.0, 0.0, 2.0, 8.0, 8.0, pool, 1)
  // Positive scroll moves content up; exposed strip is at the bottom.
  if !p1.reuse ||
    p1.full_redraw ||
    p1.redraw_area != 16.0 ||
    p1.retained_pixels != 48 ||
    p1.strips.length() != 1 ||
    p1.strips[0].y != 6.0 ||
    p1.strips[0].h != 2.0 {
    fail(
      "forward scroll plan wrong: area=\{p1.redraw_area} strips=\{p1.strips.length()}",
    )
  }
  let p2 = plan_scroll(layer, 0.0, 2.0, 0.0, 0.0, 8.0, 8.0, pool, 1)
  if !p2.reuse || p2.redraw_area != 16.0 || p2.strips[0].y != 0.0 {
    fail("reverse scroll plan wrong")
  }
  let p3 = plan_scroll(layer, 0.0, 0.0, 2.0, 1.0, 8.0, 8.0, pool, 1)
  if !p3.reuse ||
    p3.strips.length() != 2 ||
    p3.redraw_area != 1.0 * 8.0 + 2.0 * 7.0 {
    fail("diagonal plan wrong: area=\{p3.redraw_area}")
  }
  let frac = plan_scroll(layer, 0.0, 0.0, 0.0, 1.5, 8.0, 8.0, pool, 1)
  if frac.reuse || !frac.full_redraw || frac.redraw_area != 64.0 {
    fail("fractional scroll did not full-fallback")
  }
  let scaled : Layer = { ..layer, scale: 2.0, }
  let sp = plan_scroll(scaled, 0.0, 0.0, 0.0, 1.0, 8.0, 8.0, pool, 1)
  if sp.reuse || !sp.full_redraw || sp.reason != "scale changed" {
    fail("scale fallback wrong")
  }
  let gen2 = pool.device_lost()
  if gen2 != 2 {
    fail("device_lost did not advance generation")
  }
  let gp = plan_scroll(layer, 0.0, 0.0, 0.0, 1.0, 8.0, 8.0, pool, 1)
  if gp.reuse || !gp.full_redraw || gp.reason != "device generation" {
    fail("generation fallback wrong")
  }
  let pool2 = match MockTexturePool::new(2, 1) {
    Ok(p) => p
    Err(_) => fail("pool2 failed")
  }
  ignore(pool2.ensure(1, 1))
  ignore(pool2.ensure(2, 1))
  ignore(pool2.ensure(3, 1))
  let st = pool2.stats()
  if st.live != 2 || st.allocations != 3 || st.evictions != 1 {
    fail(
      "pool eviction stats wrong: live=\{st.live} alloc=\{st.allocations} ev=\{st.evictions}",
    )
  }
}

///|
test "offscreen partial update matches full render and reports redraw area" {
  let layers : Array[Layer] = [
    {
      id: 1,
      x: 0.0,
      y: 0.0,
      w: 8.0,
      h: 8.0,
      color: 0xFF204060U,
      alpha: 1.0,
      scale: 1.0,
      generation: 1,
      children: [],
    },
    {
      id: 2,
      x: 2.0,
      y: 1.0,
      w: 3.0,
      h: 4.0,
      color: 0xFFCC6633U,
      alpha: 0.5,
      scale: 1.0,
      generation: 1,
      children: [],
    },
  ]
  let pool = match MockTexturePool::new(4, 1) {
    Ok(p) => p
    Err(_) => fail("pool failed")
  }
  let full0 = render_full(layers, 8, 8, 0.0, 0.0, 0xFF000000U)
  let plan = plan_scroll(layers[0], 0.0, 0.0, 0.0, 2.0, 8.0, 8.0, pool, 1)
  let inc = render_incremental(
    full0, 0.0, 0.0, layers, plan, 8, 8, 0.0, 2.0, 0xFF000000U,
  )
  let full1 = render_full(layers, 8, 8, 0.0, 2.0, 0xFF000000U)
  let mut mismatch = 0
  for i in 0..<64 {
    if inc[i] != full1[i] {
      mismatch = mismatch + 1
    }
  }
  if mismatch != 0 {
    fail("partial update differs from full render at \{mismatch} pixels")
  }
  if plan.redraw_area >= 64.0 {
    fail("partial redraw area should be less than full: \{plan.redraw_area}")
  }
}
