// D05 rectification tests: corrected exposed-strip planning, diagonal corner
// accounting, fallbacks, software parity and real D3D11 hardware/WARP offscreen
// compositing with texture copy and pixel readback.

///|
fn rect_layer(
  id : Int32,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  color : UInt32,
  alpha : Double,
  scale : Double,
  generation : Int32,
) -> Layer {
  { id, x, y, w, h, color, alpha, scale, generation, children: [], }
}

///|
fn rect_pool(capacity : Int32, generation : Int32) -> MockTexturePool raise {
  match MockTexturePool::new(capacity, generation) {
    Ok(p) => p
    Err(e) => fail("pool create failed: \{e}")
  }
}

///|
fn rect_register(pool : MockTexturePool, layers : Array[Layer]) -> Unit {
  for layer in layers {
    ignore(pool.ensure(layer.id, layer.generation))
  }
}

///|
fn rect_check_partition(
  plan : CompositorPlan,
  w : Int32,
  h : Int32,
  dx : Double,
  dy : Double,
) -> Unit raise {
  let adx = dx.abs()
  let ady = dy.abs()
  let copy_w = (w.to_double() - adx).max(0.0)
  let copy_h = (h.to_double() - ady).max(0.0)
  let copy_area = copy_w * copy_h
  let mut strip_area = 0.0
  let strips = plan.strips
  for i in 0..<strips.length() {
    let r = strips[i]
    if r.x < 0.0 ||
      r.y < 0.0 ||
      r.x + r.w > w.to_double() ||
      r.y + r.h > h.to_double() ||
      r.w < 0.0 ||
      r.h < 0.0 {
      fail(
        "strip out of viewport: (\{r.x},\{r.y}) \{r.w}x\{r.h} viewport=\{w}x\{h}",
      )
    }
    strip_area = strip_area + r.w * r.h
    for j in (i + 1)..<strips.length() {
      let o = strips[j]
      let ow = ((r.x + r.w).min(o.x + o.w) - r.x.max(o.x)).max(0.0)
      let oh = ((r.y + r.h).min(o.y + o.h) - r.y.max(o.y)).max(0.0)
      if ow * oh > 0.0 {
        fail("exposed strips overlap: area=\{ow * oh}")
      }
    }
  }
  let area_delta = strip_area - plan.redraw_area
  if area_delta.abs() > 0.000001 {
    fail("strip area \{strip_area} != plan redraw_area \{plan.redraw_area}")
  }
  let partition_delta = strip_area + copy_area - w.to_double() * h.to_double()
  if partition_delta.abs() > 0.000001 {
    fail(
      "copy intersection \{copy_area} + strips \{strip_area} != viewport \{w * h}",
    )
  }
}

///|
test "rectified strips, diagonal corner and transparent overlay fallback" {
  let w = 16
  let h = 12
  let layer = rect_layer(1, 0.0, 0.0, 32.0, 32.0, 0xFF224466U, 1.0, 1.0, 1)
  let pool = rect_pool(4, 1)
  let p = plan_scroll(
    layer,
    0.0,
    0.0,
    3.0,
    2.0,
    w.to_double(),
    h.to_double(),
    pool,
    1,
  )
  if !p.reuse || p.full_redraw || p.strips.length() != 2 {
    fail("diagonal plan should reuse with two strips: \{p.reason}")
  }
  // Positive dy exposes the bottom strip; positive dx exposes the right strip.
  let v = p.strips[0]
  let hz = p.strips[1]
  if v.x != 0.0 || v.y != 10.0 || v.w != 16.0 || v.h != 2.0 {
    fail("vertical strip wrong: (\{v.x},\{v.y}) \{v.w}x\{v.h}")
  }
  if hz.x != 13.0 || hz.y != 0.0 || hz.w != 3.0 || hz.h != 10.0 {
    fail("horizontal strip wrong: (\{hz.x},\{hz.y}) \{hz.w}x\{hz.h}")
  }
  let expected_area = 2.0 * 16.0 + 3.0 * 10.0
  let naive_area = 2.0 * 16.0 + 3.0 * 12.0
  if p.redraw_area != expected_area || p.redraw_area >= naive_area {
    fail("diagonal area wrong: \{p.redraw_area} naive=\{naive_area}")
  }
  rect_check_partition(p, w, h, 3.0, 2.0)
  // Reverse diagonal: exposed top and left strips.
  let rv = plan_scroll(
    layer,
    0.0,
    0.0,
    -3.0,
    -2.0,
    w.to_double(),
    h.to_double(),
    pool,
    1,
  )
  if !rv.reuse ||
    rv.strips.length() != 2 ||
    rv.strips[0].y != 0.0 ||
    rv.strips[1].x != 0.0 ||
    rv.strips[1].y != 2.0 {
    fail("reverse diagonal strip placement wrong")
  }
  rect_check_partition(rv, w, h, -3.0, -2.0)
  // Mixed signs.
  let mixed = plan_scroll(
    layer,
    0.0,
    0.0,
    3.0,
    -2.0,
    w.to_double(),
    h.to_double(),
    pool,
    1,
  )
  if !mixed.reuse ||
    mixed.strips[0].y != 0.0 ||
    mixed.strips[1].x != 13.0 ||
    mixed.strips[1].y != 2.0 ||
    mixed.strips[1].h != 10.0 {
    fail("mixed diagonal strip placement wrong")
  }
  rect_check_partition(mixed, w, h, 3.0, -2.0)
  // Unchanged scroll is a zero-area reuse.
  let same = plan_scroll(
    layer,
    3.0,
    2.0,
    3.0,
    2.0,
    w.to_double(),
    h.to_double(),
    pool,
    1,
  )
  if !same.reuse ||
    same.full_redraw ||
    same.redraw_area != 0.0 ||
    same.strips.length() != 0 ||
    same.reason != "unchanged" {
    fail("unchanged plan wrong")
  }
  // Large and NaN displacements fall back.
  let large = plan_scroll(
    layer,
    0.0,
    0.0,
    16.0,
    0.0,
    w.to_double(),
    h.to_double(),
    pool,
    1,
  )
  if large.reuse ||
    !large.full_redraw ||
    large.redraw_area != w.to_double() * h.to_double() {
    fail("large scroll did not full-fallback")
  }
  let nan = plan_scroll(
    layer,
    0.0,
    0.0,
    0.0 / 0.0,
    0.0,
    w.to_double(),
    h.to_double(),
    pool,
    1,
  )
  if nan.reuse || !nan.full_redraw {
    fail("NaN scroll did not full-fallback")
  }
  // Transparent overlay falls back to full redraw.
  let overlay = rect_layer(2, 1.0, 1.0, 6.0, 5.0, 0x80FF0000U, 0.5, 1.0, 1)
  let ov = plan_scroll(
    overlay,
    0.0,
    0.0,
    0.0,
    1.0,
    w.to_double(),
    h.to_double(),
    pool,
    1,
  )
  if ov.reuse || !ov.full_redraw || ov.reason != "transparent overlay" {
    fail("transparent overlay did not full-fallback: \{ov.reason}")
  }
}

///|
test "strict residency, eviction and generation invalidation" {
  let w = 8.0
  let h = 8.0
  let l1 = rect_layer(1, 0.0, 0.0, 16.0, 16.0, 0xFF112233U, 1.0, 1.0, 1)
  let l2 = rect_layer(2, 0.0, 0.0, 4.0, 4.0, 0xFF445566U, 1.0, 1.0, 1)
  let pool = rect_pool(2, 1)
  ignore(pool.ensure(1, 1))
  ignore(pool.ensure(2, 1))
  if !pool.contains(1) || !pool.contains(2) || pool.contains(3) {
    fail("pool contains state wrong")
  }
  let resident = plan_scroll_resident(l1, 0.0, 0.0, 0.0, 2.0, w, h, pool, 1)
  if !resident.reuse || resident.full_redraw || resident.redraw_area != 16.0 {
    fail("resident plan should reuse: \{resident.reason}")
  }
  // Adding a third texture evicts the oldest entry (layer 1).
  ignore(pool.ensure(3, 1))
  if pool.contains(1) || !pool.contains(2) || !pool.contains(3) {
    fail("eviction did not remove oldest entry")
  }
  let evicted = plan_scroll_resident(l1, 0.0, 0.0, 0.0, 2.0, w, h, pool, 1)
  if evicted.reuse ||
    !evicted.full_redraw ||
    evicted.reason != "texture missing/evicted" ||
    evicted.redraw_area != 64.0 {
    fail("evicted texture did not full-fallback: \{evicted.reason}")
  }
  // Device generation invalidation clears the pool and forces full redraw.
  let gen2 = pool.device_lost()
  if gen2 != 2 || pool.contains(2) {
    fail("device_lost did not invalidate entries")
  }
  let stale = plan_scroll_resident(l2, 0.0, 0.0, 0.0, 2.0, w, h, pool, 1)
  if stale.reuse || !stale.full_redraw || stale.reason != "device generation" {
    fail("generation mismatch did not full-fallback: \{stale.reason}")
  }
}

///|
test "software incremental equals full on nonuniform diagonal/reverse scrolls" {
  let w = 32
  let h = 24
  let bg = 0xFF000000U
  let layers : Array[Layer] = [
    rect_layer(1, 0.0, 0.0, 64.0, 64.0, 0xFF102030U, 1.0, 1.0, 1),
    rect_layer(2, 3.0, 2.0, 11.0, 7.0, 0xFFAA5511U, 1.0, 1.0, 1),
    rect_layer(3, 12.0, 8.0, 7.0, 9.0, 0xFF11CC44U, 1.0, 1.0, 1),
    rect_layer(4, 1.0, 10.0, 6.0, 4.0, 0xFFFFCC00U, 1.0, 1.0, 1),
    rect_layer(5, 20.0, 0.0, 4.0, 14.0, 0xFFEEEEEEU, 1.0, 1.0, 1),
  ]
  let pool = rect_pool(8, 1)
  rect_register(pool, layers)
  let scrolls : Array[(Double, Double)] = [
    (0.0, 3.0),
    (4.0, 3.0),
    (4.0, 0.0),
    (2.0, 0.0),
    (2.0, 4.0),
    (7.0, 4.0),
    (7.0, 2.0),
    (5.0, 2.0),
    (5.0, 6.0),
    (0.0, 6.0),
    (0.0, 1.0),
    (3.0, 5.0),
    (0.0, 0.0),
  ]
  let mut prev_sx = 0.0
  let mut prev_sy = 0.0
  let mut prev = render_full(layers, w, h, 0.0, 0.0, bg)
  for target in scrolls {
    let sx = target.0
    let sy = target.1
    let plan = plan_frame_scroll(
      layers,
      prev_sx,
      prev_sy,
      sx,
      sy,
      w.to_double(),
      h.to_double(),
      pool,
      1,
    )
    if !plan.reuse || plan.full_redraw || plan.reason != "reuse" {
      fail("expected reuse plan at (\{sx},\{sy}): \{plan.reason}")
    }
    if plan.redraw_area >= w.to_double() * h.to_double() {
      fail("integer scroll redraw area not partial: \{plan.redraw_area}")
    }
    let dx = sx - prev_sx
    let dy = sy - prev_sy
    let expected_area = dy.abs() * w.to_double() +
      dx.abs() * (h.to_double() - dy.abs())
    let area_delta = plan.redraw_area - expected_area
    if area_delta.abs() > 0.000001 {
      fail("redraw area formula wrong at (\{sx},\{sy})")
    }
    if dx != 0.0 && dy != 0.0 {
      let naive_area = dy.abs() * w.to_double() + dx.abs() * h.to_double()
      if plan.redraw_area >= naive_area {
        fail(
          "diagonal corner double-counted at (\{sx},\{sy}): area=\{plan.redraw_area} naive=\{naive_area}",
        )
      }
    }
    rect_check_partition(plan, w, h, dx, dy)
    let inc = render_incremental(
      prev, prev_sx, prev_sy, layers, plan, w, h, sx, sy, bg,
    )
    let full = render_full(layers, w, h, sx, sy, bg)
    let diff = compare_pixels(full, inc, w)
    if diff.different {
      fail(
        "software partial mismatch at scroll (\{sx},\{sy}): \{diff.describe()}",
      )
    }
    prev = inc
    prev_sx = sx
    prev_sy = sy
  }
  // Software fallback cases all produce full redraw identical to full render.
  let overlay_scene : Array[Layer] = [
    ..layers,
    rect_layer(6, 2.0, 2.0, 10.0, 8.0, 0x80FF2200U, 0.5, 1.0, 1),
  ]
  let overlay_pool = rect_pool(8, 1)
  rect_register(overlay_pool, overlay_scene)
  let overlay_plan = plan_frame_scroll(
    overlay_scene,
    0.0,
    0.0,
    0.0,
    2.0,
    w.to_double(),
    h.to_double(),
    overlay_pool,
    1,
  )
  if overlay_plan.reuse ||
    !overlay_plan.full_redraw ||
    overlay_plan.reason != "transparent overlay" ||
    overlay_plan.redraw_area != w.to_double() * h.to_double() {
    fail("overlay frame plan should full-fallback")
  }
  let overlay_prev = render_full(overlay_scene, w, h, 0.0, 0.0, bg)
  let overlay_inc = render_incremental(
    overlay_prev, 0.0, 0.0, overlay_scene, overlay_plan, w, h, 0.0, 2.0, bg,
  )
  let overlay_full = render_full(overlay_scene, w, h, 0.0, 2.0, bg)
  let overlay_diff = compare_pixels(overlay_full, overlay_inc, w)
  if overlay_diff.different {
    fail("overlay full fallback mismatch: \{overlay_diff.describe()}")
  }
  // Fractional frame scroll fallback.
  let frac_plan = plan_frame_scroll(
    layers,
    0.0,
    0.0,
    0.0,
    1.5,
    w.to_double(),
    h.to_double(),
    pool,
    1,
  )
  if frac_plan.reuse ||
    !frac_plan.full_redraw ||
    frac_plan.reason != "fractional/large scroll" {
    fail("fractional frame plan did not fallback: \{frac_plan.reason}")
  }
  let frac_inc = render_incremental(
    render_full(layers, w, h, 0.0, 0.0, bg),
    0.0,
    0.0,
    layers,
    frac_plan,
    w,
    h,
    0.0,
    1.5,
    bg,
  )
  let frac_full = render_full(layers, w, h, 0.0, 1.5, bg)
  let frac_diff = compare_pixels(frac_full, frac_inc, w)
  if frac_diff.different {
    fail("fractional full fallback mismatch: \{frac_diff.describe()}")
  }
  // Scale and generation frame fallbacks.
  let scaled_scene : Array[Layer] = [
    ..layers,
    rect_layer(7, 1.0, 1.0, 4.0, 4.0, 0xFF00FF00U, 1.0, 2.0, 1),
  ]
  let scale_plan = plan_frame_scroll(
    scaled_scene,
    0.0,
    0.0,
    0.0,
    1.0,
    w.to_double(),
    h.to_double(),
    pool,
    1,
  )
  if scale_plan.reuse ||
    !scale_plan.full_redraw ||
    scale_plan.reason != "scale changed" {
    fail("scale frame plan did not fallback")
  }
  let gen_pool = rect_pool(8, 1)
  rect_register(gen_pool, layers)
  ignore(gen_pool.device_lost())
  let gen_plan = plan_frame_scroll(
    layers,
    0.0,
    0.0,
    0.0,
    1.0,
    w.to_double(),
    h.to_double(),
    gen_pool,
    1,
  )
  if gen_plan.reuse ||
    !gen_plan.full_redraw ||
    gen_plan.reason != "device generation" {
    fail("generation frame plan did not fallback")
  }
  // Eviction frame fallback uses an integer delta so only residency triggers it.
  let evict_pool = rect_pool(2, 1)
  ignore(evict_pool.ensure(1, 1))
  ignore(evict_pool.ensure(2, 1))
  ignore(evict_pool.ensure(3, 1))
  let evict_plan = plan_frame_scroll(
    layers,
    0.0,
    0.0,
    0.0,
    1.0,
    w.to_double(),
    h.to_double(),
    evict_pool,
    1,
  )
  if evict_plan.reuse ||
    !evict_plan.full_redraw ||
    evict_plan.reason != "texture missing/evicted" {
    fail("eviction frame plan did not fallback: \{evict_plan.reason}")
  }
  // compare_pixels reports first coordinate, expected and actual value.
  let expected : Array[UInt32] = [1U, 2U, 3U, 4U, 5U, 6U]
  let actual : Array[UInt32] = [1U, 2U, 0xAAU, 4U, 0xBBU, 6U]
  let diff = compare_pixels(expected, actual, 3)
  if !diff.different ||
    diff.x != 2 ||
    diff.y != 0 ||
    diff.index != 2 ||
    diff.expected != 3U ||
    diff.actual != 0xAAU ||
    diff.mismatch_count != 2 {
    fail("compare_pixels diff wrong: \{diff.describe()}")
  }
  let same = compare_pixels(expected, expected, 3)
  if same.different || same.mismatch_count != 0 {
    fail("compare_pixels identical wrong")
  }
}

///|
fn gpu_expect_unit(
  res : Result[Unit, CompositorGpuError],
  context : String,
) -> Unit raise {
  match res {
    Ok(_) => ()
    Err(e) => fail("\{context}: \{e.to_string()}")
  }
}

///|
fn gpu_expect_texture(
  dev : GpuDevice,
  w : Int32,
  h : Int32,
  context : String,
) -> GpuTexture raise {
  match dev.create_texture(w, h) {
    Ok(t) => t
    Err(e) => fail("\{context}: create_texture failed: \{e.to_string()}")
  }
}

///|
fn gpu_expect_readback(
  dev : GpuDevice,
  tex : GpuTexture,
  context : String,
) -> Array[UInt32] raise {
  match dev.readback(tex) {
    Ok(pixels) => pixels
    Err(e) => fail("\{context}: readback failed: \{e.to_string()}")
  }
}

///|
fn gpu_expect_incremental(
  res : Result[GpuIncrementalReport, CompositorGpuError],
  context : String,
) -> GpuIncrementalReport raise {
  match res {
    Ok(r) => r
    Err(e) => fail("\{context}: gpu incremental failed: \{e.to_string()}")
  }
}

///|
fn gpu_scene_layers() -> Array[Layer] {
  [
    rect_layer(1, 0.0, 0.0, 64.0, 64.0, 0xFF102030U, 1.0, 1.0, 1),
    rect_layer(2, 3.0, 2.0, 11.0, 7.0, 0xFFAA5511U, 1.0, 1.0, 1),
    rect_layer(3, 12.0, 8.0, 7.0, 9.0, 0xFF11CC44U, 1.0, 1.0, 1),
    rect_layer(4, 1.0, 10.0, 6.0, 4.0, 0xFFFFCC00U, 1.0, 1.0, 1),
    rect_layer(5, 20.0, 0.0, 4.0, 14.0, 0xFFEEEEEEU, 1.0, 1.0, 1),
  ]
}

///|
fn gpu_adapter_label(adapter : CompositorAdapter) -> String {
  match adapter {
    CompositorHardware => "HARDWARE"
    CompositorWarp => "WARP"
  }
}

///|
fn gpu_try_device(
  adapter : CompositorAdapter,
) -> Result[GpuDevice, CompositorGpuError] {
  match adapter {
    CompositorHardware => GpuDevice::create_hardware()
    CompositorWarp => GpuDevice::create_warp()
  }
}

///|
fn gpu_run_integer_scroll_suite(
  dev : GpuDevice,
  label : String,
) -> (Array[Array[UInt32]], Array[Double]) raise {
  let w = 32
  let h = 24
  let bg = 0xFF000000U
  let layers = gpu_scene_layers()
  let pool = rect_pool(8, 1)
  rect_register(pool, layers)
  let removed = dev.device_removed_reason()
  if removed != 0 {
    fail(
      "\{label}: device removed reason=0x\{removed.reinterpret_as_uint().to_string(radix=16)}",
    )
  }
  let mut prev = gpu_expect_texture(dev, w, h, "\{label} prev")
  let mut next = gpu_expect_texture(dev, w, h, "\{label} next")
  let reference = gpu_expect_texture(dev, w, h, "\{label} reference")
  gpu_expect_unit(
    gpu_render_full(dev, prev, layers, w, h, 0.0, 0.0, bg),
    "\{label} initial full",
  )
  let cpu0 = render_full(layers, w, h, 0.0, 0.0, bg)
  let rd0 = gpu_expect_readback(dev, prev, "\{label} initial")
  let diff0 = compare_pixels(cpu0, rd0, w)
  if diff0.different {
    fail("\{label}: initial upload/readback differs: \{diff0.describe()}")
  }
  let scrolls : Array[(Double, Double)] = [
    (0.0, 3.0),
    (4.0, 3.0),
    (4.0, 0.0),
    (2.0, 0.0),
    (2.0, 4.0),
    (7.0, 4.0),
    (7.0, 2.0),
    (5.0, 2.0),
    (5.0, 6.0),
    (0.0, 6.0),
    (0.0, 1.0),
    (3.0, 5.0),
    (0.0, 0.0),
  ]
  let mut prev_sx = 0.0
  let mut prev_sy = 0.0
  let areas : Array[Double] = []
  let frames : Array[Array[UInt32]] = [rd0]
  let mut total_update_pixels = 0.0
  for target in scrolls {
    let sx = target.0
    let sy = target.1
    let plan = plan_frame_scroll(
      layers,
      prev_sx,
      prev_sy,
      sx,
      sy,
      w.to_double(),
      h.to_double(),
      pool,
      1,
    )
    if !plan.reuse || plan.full_redraw || plan.reason != "reuse" {
      fail("\{label}: expected reuse plan at (\{sx},\{sy}): \{plan.reason}")
    }
    if plan.redraw_area >= w.to_double() * h.to_double() {
      fail("\{label}: redraw area not less than full: \{plan.redraw_area}")
    }
    let dx = sx - prev_sx
    let dy = sy - prev_sy
    rect_check_partition(plan, w, h, dx, dy)
    let expected_area = dy.abs() * w.to_double() +
      dx.abs() * (h.to_double() - dy.abs())
    let area_delta = plan.redraw_area - expected_area
    if area_delta.abs() > 0.000001 {
      fail("\{label}: redraw area formula wrong at (\{sx},\{sy})")
    }
    if dx != 0.0 && dy != 0.0 {
      let naive_area = dy.abs() * w.to_double() + dx.abs() * h.to_double()
      if plan.redraw_area >= naive_area {
        fail("\{label}: diagonal corner double-counted at (\{sx},\{sy})")
      }
    }
    let report = gpu_expect_incremental(
      gpu_render_incremental(
        dev, prev, next, layers, plan, w, h, prev_sx, prev_sy, sx, sy, bg,
      ),
      "\{label} step (\{sx},\{sy})",
    )
    if report.full_redraw || report.reason != "reuse" {
      fail("\{label}: unexpected full redraw at (\{sx},\{sy})")
    }
    if report.upload_calls != 0 || report.upload_pixels != 0L {
      fail("\{label}: incremental performed full upload at (\{sx},\{sy})")
    }
    if report.copy_calls != 1 {
      fail(
        "\{label}: expected one GPU copy at (\{sx},\{sy}), got \{report.copy_calls}",
      )
    }
    let copy_w = w - dx.abs().to_int()
    let copy_h = h - dy.abs().to_int()
    let expected_copy = copy_w * copy_h
    if report.copy_pixels.to_double() != expected_copy.to_double() {
      fail(
        "\{label}: copy pixels \{report.copy_pixels} != \{expected_copy} at (\{sx},\{sy})",
      )
    }
    if report.update_calls != plan.strips.length() {
      fail(
        "\{label}: update calls \{report.update_calls} != strips \{plan.strips.length()}",
      )
    }
    let update_delta = report.update_pixels.to_double() - plan.redraw_area
    if update_delta.abs() > 0.000001 {
      fail(
        "\{label}: update pixels \{report.update_pixels} != redraw area \{plan.redraw_area}",
      )
    }
    let covered = report.update_pixels.to_double() +
      report.copy_pixels.to_double()
    if covered != (w * h).to_double() {
      fail("\{label}: copy+update did not cover destination at (\{sx},\{sy})")
    }
    gpu_expect_unit(
      gpu_render_full(dev, reference, layers, w, h, sx, sy, bg),
      "\{label} reference (\{sx},\{sy})",
    )
    let inc_pixels = gpu_expect_readback(dev, next, "\{label} incremental")
    let ref_pixels = gpu_expect_readback(dev, reference, "\{label} reference")
    let diff = compare_pixels(ref_pixels, inc_pixels, w)
    if diff.different {
      fail(
        "\{label}: incremental != full at scroll (\{sx},\{sy}): \{diff.describe()}",
      )
    }
    let cpu_full = render_full(layers, w, h, sx, sy, bg)
    let cpu_diff = compare_pixels(cpu_full, inc_pixels, w)
    if cpu_diff.different {
      fail(
        "\{label}: GPU readback != CPU reference at (\{sx},\{sy}): \{cpu_diff.describe()}",
      )
    }
    println(
      "[compositor][gpu][\{label}] scroll=(\{sx},\{sy}) redraw_area=\{plan.redraw_area} copy=\{report.copy_pixels}px update=\{report.update_pixels}px strips=\{plan.strips.length()} diff=\{diff.describe()}",
    )
    areas.push(plan.redraw_area)
    frames.push(inc_pixels)
    total_update_pixels = total_update_pixels + report.update_pixels.to_double()
    let tmp = prev
    prev = next
    next = tmp
    prev_sx = sx
    prev_sy = sy
  }
  let stats_before_release = dev.stats()
  if stats_before_release.live_textures != 3 {
    fail(
      "\{label}: expected 3 live textures, got \{stats_before_release.live_textures}",
    )
  }
  println(
    "[compositor][gpu][\{label}] integer scroll suite done: total_update_pixels=\{total_update_pixels} stats=\{stats_before_release.describe()}",
  )
  gpu_expect_unit(dev.release_texture(prev), "\{label} release prev")
  gpu_expect_unit(dev.release_texture(next), "\{label} release next")
  gpu_expect_unit(dev.release_texture(reference), "\{label} release reference")
  let stats_after_release = dev.stats()
  if stats_after_release.live_textures != 0 {
    fail(
      "\{label}: live textures after release=\{stats_after_release.live_textures}",
    )
  }
  if stats_after_release.staging_created != stats_after_release.staging_released {
    fail(
      "\{label}: staging leak created=\{stats_after_release.staging_created} released=\{stats_after_release.staging_released}",
    )
  }
  if stats_after_release.staging_created == 0 {
    fail("\{label}: no readback staging texture was used")
  }
  (frames, areas)
}

///|
fn gpu_verify_full_fallback(
  dev : GpuDevice,
  next : GpuTexture,
  reference : GpuTexture,
  layers : Array[Layer],
  plan : CompositorPlan,
  w : Int32,
  h : Int32,
  prev_sx : Double,
  prev_sy : Double,
  sx : Double,
  sy : Double,
  bg : UInt32,
  label : String,
) -> Unit raise {
  if plan.reuse || !plan.full_redraw {
    fail("\{label}: expected full-redraw plan, got \{plan.reason}")
  }
  if plan.redraw_area != w.to_double() * h.to_double() {
    fail("\{label}: fallback redraw area not full: \{plan.redraw_area}")
  }
  let report = gpu_expect_incremental(
    gpu_render_incremental(
      dev, next, next, layers, plan, w, h, prev_sx, prev_sy, sx, sy, bg,
    ),
    label,
  )
  if !report.full_redraw || report.reason != plan.reason {
    fail("\{label}: GPU report not full fallback")
  }
  if report.upload_calls != 1 ||
    report.copy_calls != 0 ||
    report.update_calls != 0 ||
    report.upload_pixels.to_double() != (w * h).to_double() {
    fail("\{label}: fallback used partial GPU ops: \{report.describe()}")
  }
  if report.redraw_area != w.to_double() * h.to_double() {
    fail("\{label}: GPU fallback report area wrong: \{report.redraw_area}")
  }
  gpu_expect_unit(
    gpu_render_full(dev, reference, layers, w, h, sx, sy, bg),
    "\{label} reference",
  )
  let result_pixels = gpu_expect_readback(dev, next, "\{label} result")
  let ref_pixels = gpu_expect_readback(dev, reference, "\{label} reference")
  let diff = compare_pixels(ref_pixels, result_pixels, w)
  if diff.different {
    fail("\{label}: fallback result != full: \{diff.describe()}")
  }
  let cpu_full = render_full(layers, w, h, sx, sy, bg)
  let cpu_diff = compare_pixels(cpu_full, result_pixels, w)
  if cpu_diff.different {
    fail("\{label}: GPU fallback != CPU full: \{cpu_diff.describe()}")
  }
  println(
    "[compositor][gpu][fallback] \{label}: reason=\{plan.reason} redraw_area=\{report.redraw_area} upload=\{report.upload_pixels}px diff=\{diff.describe()}",
  )
}

///|
fn gpu_run_fallback_suite(dev : GpuDevice, label : String) -> Unit raise {
  let w = 24
  let h = 16
  let bg = 0xFF000000U
  let layers = gpu_scene_layers()
  let pool = rect_pool(8, 1)
  rect_register(pool, layers)
  let prev = gpu_expect_texture(dev, w, h, "\{label} fallback prev")
  let next = gpu_expect_texture(dev, w, h, "\{label} fallback next")
  let reference = gpu_expect_texture(dev, w, h, "\{label} fallback reference")
  gpu_expect_unit(
    gpu_render_full(dev, prev, layers, w, h, 0.0, 0.0, bg),
    "\{label} fallback initial",
  )
  // Fractional displacement.
  let frac_plan = plan_frame_scroll(
    layers,
    0.0,
    0.0,
    0.0,
    1.5,
    w.to_double(),
    h.to_double(),
    pool,
    1,
  )
  if frac_plan.reason != "fractional/large scroll" {
    fail("\{label}: fractional reason wrong: \{frac_plan.reason}")
  }
  gpu_verify_full_fallback(
    dev,
    next,
    reference,
    layers,
    frac_plan,
    w,
    h,
    0.0,
    0.0,
    0.0,
    1.5,
    bg,
    "\{label} fractional",
  )
  // Large displacement.
  let large_plan = plan_frame_scroll(
    layers,
    0.0,
    0.0,
    w.to_double(),
    0.0,
    w.to_double(),
    h.to_double(),
    pool,
    1,
  )
  if large_plan.reason != "fractional/large scroll" {
    fail("\{label}: large reason wrong: \{large_plan.reason}")
  }
  gpu_verify_full_fallback(
    dev,
    next,
    reference,
    layers,
    large_plan,
    w,
    h,
    0.0,
    0.0,
    w.to_double(),
    0.0,
    bg,
    "\{label} large",
  )
  // Scale change.
  let scaled_layers : Array[Layer] = [
    ..layers,
    rect_layer(7, 1.0, 1.0, 4.0, 4.0, 0xFF00FF00U, 1.0, 2.0, 1),
  ]
  let scale_plan = plan_frame_scroll(
    scaled_layers,
    0.0,
    0.0,
    0.0,
    2.0,
    w.to_double(),
    h.to_double(),
    pool,
    1,
  )
  if scale_plan.reason != "scale changed" {
    fail("\{label}: scale reason wrong: \{scale_plan.reason}")
  }
  gpu_verify_full_fallback(
    dev,
    next,
    reference,
    scaled_layers,
    scale_plan,
    w,
    h,
    0.0,
    0.0,
    0.0,
    2.0,
    bg,
    "\{label} scale",
  )
  // Semi-transparent overlay.
  let overlay_layers : Array[Layer] = [
    ..layers,
    rect_layer(8, 2.0, 2.0, 10.0, 8.0, 0x80FF2200U, 0.5, 1.0, 1),
  ]
  let overlay_plan = plan_frame_scroll(
    overlay_layers,
    0.0,
    0.0,
    0.0,
    2.0,
    w.to_double(),
    h.to_double(),
    pool,
    1,
  )
  if overlay_plan.reason != "transparent overlay" {
    fail("\{label}: overlay reason wrong: \{overlay_plan.reason}")
  }
  gpu_verify_full_fallback(
    dev,
    next,
    reference,
    overlay_layers,
    overlay_plan,
    w,
    h,
    0.0,
    0.0,
    0.0,
    2.0,
    bg,
    "\{label} overlay",
  )
  // Device generation invalidation invalidates pool residency.
  let gen2 = pool.device_lost()
  if gen2 != 2 || pool.contains(1) {
    fail("\{label}: device_lost did not invalidate pool")
  }
  let gen_plan = plan_frame_scroll(
    layers,
    0.0,
    0.0,
    0.0,
    2.0,
    w.to_double(),
    h.to_double(),
    pool,
    1,
  )
  if gen_plan.reason != "device generation" {
    fail("\{label}: generation reason wrong: \{gen_plan.reason}")
  }
  gpu_verify_full_fallback(
    dev,
    next,
    reference,
    layers,
    gen_plan,
    w,
    h,
    0.0,
    0.0,
    0.0,
    2.0,
    bg,
    "\{label} generation",
  )
  // Resource eviction from a capacity-limited mock pool.
  let evict_pool = rect_pool(2, 1)
  ignore(evict_pool.ensure(1, 1))
  ignore(evict_pool.ensure(2, 1))
  ignore(evict_pool.ensure(3, 1))
  if evict_pool.contains(1) {
    fail("\{label}: expected layer 1 evicted")
  }
  let evict_plan = plan_frame_scroll(
    layers,
    0.0,
    0.0,
    0.0,
    2.0,
    w.to_double(),
    h.to_double(),
    evict_pool,
    1,
  )
  if evict_plan.reason != "texture missing/evicted" {
    fail("\{label}: eviction reason wrong: \{evict_plan.reason}")
  }
  gpu_verify_full_fallback(
    dev,
    next,
    reference,
    layers,
    evict_plan,
    w,
    h,
    0.0,
    0.0,
    0.0,
    2.0,
    bg,
    "\{label} eviction",
  )
  let stats = dev.stats()
  if stats.live_textures != 3 {
    fail("\{label}: fallback suite live textures=\{stats.live_textures}")
  }
  // Device release must refuse while textures are still alive (paired release).
  match dev.release() {
    Ok(_) => fail("\{label}: release device with live textures must fail")
    Err(e) => {
      if e.hresult == 0 || !e.stage.contains("release device") {
        fail(
          "\{label}: live-texture release error erased HRESULT/stage: \{e.to_string()}",
        )
      }
      if dev.is_released() {
        fail("\{label}: device marked released despite live textures")
      }
    }
  }
  // Invalid texture dimensions report explicit error, not silent success.
  match dev.create_texture(0, 4) {
    Ok(_) => fail("\{label}: zero-width texture creation must fail")
    Err(e) =>
      if e.hresult != -2147024809 || !e.stage.contains("create_texture") {
        fail("\{label}: create_texture error wrong: \{e.to_string()}")
      }
  }
  gpu_expect_unit(dev.release_texture(prev), "\{label} fallback release prev")
  gpu_expect_unit(dev.release_texture(next), "\{label} fallback release next")
  gpu_expect_unit(
    dev.release_texture(reference),
    "\{label} fallback release ref",
  )
  let after = dev.stats()
  if after.live_textures != 0 || after.staging_created != after.staging_released {
    fail(
      "\{label}: fallback resource leak live=\{after.live_textures} staging=\{after.staging_released}/\{after.staging_created}",
    )
  }
  println(
    "[compositor][gpu][fallback][\{label}] all fallback cases verified; stats=\{after.describe()}",
  )
}

///|
test "gpu hardware/WARP offscreen copy/readback matches full and reports redraw area" {
  let adapters : Array[CompositorAdapter] = [CompositorHardware, CompositorWarp]
  let mut hw_ok = false
  let mut warp_ok = false
  let mut hw_frames : Array[Array[UInt32]] = []
  let mut warp_frames : Array[Array[UInt32]] = []
  let mut hw_areas : Array[Double] = []
  let mut warp_areas : Array[Double] = []
  let mut ran_any = false
  for adapter in adapters {
    let label = gpu_adapter_label(adapter)
    match gpu_try_device(adapter) {
      Err(e) => println("[compositor][gpu] \{label} BLOCKED: \{e.to_string()}")
      Ok(dev) => {
        ran_any = true
        let info = dev.adapter_info()
        println("[compositor][gpu] \{label} adapter: \{info.describe()}")
        let evidence = gpu_run_integer_scroll_suite(dev, label)
        let frames = evidence.0
        let areas = evidence.1
        let stats = dev.stats()
        println(
          "[compositor][gpu][\{label}] post-suite stats: \{stats.describe()} global_live_devices=\{gpu_live_device_count()} global_live_textures=\{gpu_live_texture_count()}",
        )
        if adapter is CompositorHardware {
          hw_ok = true
          hw_frames = frames
          hw_areas = areas
        } else {
          warp_ok = true
          warp_frames = frames
          warp_areas = areas
        }
        gpu_expect_unit(dev.release(), "\{label} release device")
        println(
          "[compositor][gpu][\{label}] device released; global_live_devices=\{gpu_live_device_count()} global_live_textures=\{gpu_live_texture_count()}",
        )
      }
    }
  }
  if !ran_any {
    println(
      "[compositor][gpu] BLOCKED: no D3D11 HARDWARE or WARP device available",
    )
    return
  }
  if hw_ok && warp_ok {
    if hw_frames.length() != warp_frames.length() {
      fail("hardware/warp frame count mismatch")
    }
    let mut pixel_count = 0
    for f in 0..<hw_frames.length() {
      if hw_frames[f].length() != warp_frames[f].length() {
        fail("hardware/warp pixel array length mismatch at frame \{f}")
      }
      let diff = compare_pixels(hw_frames[f], warp_frames[f], 32)
      if diff.different {
        fail("hardware vs warp pixels differ at frame \{f}: \{diff.describe()}")
      }
      pixel_count = pixel_count + hw_frames[f].length()
    }
    println(
      "[compositor][gpu] hardware vs warp pixels identical across \{hw_frames.length()} frames; compared_pixels=\{pixel_count} first_diff=none",
    )
    if hw_areas.length() != warp_areas.length() {
      fail("hardware/warp redraw area count mismatch")
    }
    let mut total_hw = 0.0
    let mut total_warp = 0.0
    for i in 0..<hw_areas.length() {
      let area_delta = hw_areas[i] - warp_areas[i]
      if area_delta.abs() > 0.000001 {
        fail(
          "hardware/warp redraw area mismatch at step \{i}: \{hw_areas[i]} vs \{warp_areas[i]}",
        )
      }
      total_hw = total_hw + hw_areas[i]
      total_warp = total_warp + warp_areas[i]
    }
    println(
      "[compositor][gpu] hardware vs warp redraw_area all \{hw_areas.length()} steps equal; total hw=\{total_hw} warp=\{total_warp}",
    )
  } else if hw_ok {
    println("[compositor][gpu] hardware vs warp compare skipped: WARP BLOCKED")
  } else {
    println(
      "[compositor][gpu] hardware vs warp compare skipped: HARDWARE BLOCKED",
    )
  }
}

///|
test "gpu hardware/WARP fallback cases full-redraw and match reference" {
  let adapters : Array[CompositorAdapter] = [CompositorHardware, CompositorWarp]
  let mut ran_any = false
  for adapter in adapters {
    let label = gpu_adapter_label(adapter)
    match gpu_try_device(adapter) {
      Err(e) =>
        println(
          "[compositor][gpu][fallback] \{label} BLOCKED: \{e.to_string()}",
        )
      Ok(dev) => {
        ran_any = true
        let info = dev.adapter_info()
        println(
          "[compositor][gpu][fallback] \{label} adapter: \{info.describe()}",
        )
        gpu_run_fallback_suite(dev, label)
        gpu_expect_unit(dev.release(), "\{label} fallback release device")
        println(
          "[compositor][gpu][fallback][\{label}] device released; global_live_devices=\{gpu_live_device_count()} global_live_textures=\{gpu_live_texture_count()}",
        )
      }
    }
  }
  if !ran_any {
    println(
      "[compositor][gpu][fallback] BLOCKED: no D3D11 HARDWARE or WARP device available",
    )
  }
}
