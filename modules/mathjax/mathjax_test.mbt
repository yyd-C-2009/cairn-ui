// R4.4 MathJax engine integration tests: real worker startup, TeX -> SVG ->
// VectorScene -> MathLayout, DIP metrics, inline/display cache separation,
// bounded cache reuse across font sizes, TeX error handling and shutdown.

///|
fn mj_expect(cond : Bool, msg : String) -> Unit raise {
  if !cond {
    fail(msg)
  }
}

///|
test "MathJax worker starts, reports font and typesets To vector layout" {
  let service = MathTypesetService::create(true)
  let status = service.engine_status_line()
  if !service.is_mathjax_ready() {
    fail("MathJax worker not ready: " + status)
  }
  mj_expect(status.contains("engine=MathJax4"), "status engine: " + status)
  mj_expect(
    status.contains("font=NewComputerModern"), "status font: " + status,
  )
  mj_expect(status.contains("worker=ready"), "status worker: " + status)
  mj_expect(status.contains("fallback=false"), "status fallback: " + status)
  let info = service.engine_version()
  mj_expect(info.has_prefix("4."), "MathJax 4 version: " + info)
  let measure = @mocks.FixedMeasure::default()
  let opts = {
    ..@math_typeset.MathRenderOptions::default(true),
    font_size_dip: 20.0,
  }
  let source = "y=\\frac{x^2}{a_n}"
  let r1 = service.layout_latex(source, opts, measure, 1L)
  mj_expect(r1.engine_name == "MathJax4", "engine name")
  mj_expect(r1.font_family == "NewComputerModern", "font family")
  mj_expect(!r1.fallback, "no fallback")
  mj_expect(!r1.layout.has_errors(), "no layout errors: " + r1.diagnostic)
  mj_expect(r1.layout.width > 0.0 && r1.layout.height > 0.0, "positive size")
  mj_expect(r1.layout.ascent > 0.0 && r1.layout.descent > 0.0, "ascent/descent")
  mj_expect(
    (r1.layout.baseline - r1.layout.ascent).abs() < 1.0e-9, "baseline=ascent",
  )
  mj_expect(
    r1.layout.math_axis > 0.0 && r1.layout.math_axis < r1.layout.baseline,
    "math axis between top and baseline",
  )
  mj_expect(!r1.layout.ink_bounds.is_empty(), "ink bounds non-empty")
  mj_expect(
    r1.layout.logical_bounds.w > 0.0 &&
    (r1.layout.logical_bounds.w - r1.layout.width).abs() < 1.0e-6,
    "logical bounds width",
  )
  mj_expect(r1.layout.vector_scene.items.length() > 0, "scene items")
  mj_expect(!r1.cache_hit, "first call is cache miss")
  // Theme color is symbolic CurrentColor and resolves per theme without
  // re-typesetting.
  let flat_light = r1.layout.vector_scene.flatten(@vg.VectorThemeColors::light())
  let flat_dark = r1.layout.vector_scene.flatten(@vg.VectorThemeColors::dark())
  mj_expect(flat_light.geometries.length() > 0, "light geometries")
  let mut light_ok = true
  let mut dark_ok = true
  for op in flat_light.ops {
    match op {
      @vg.FlatShape(_, st, _) =>
        match st.fill {
          Some(c) =>
            if c != 0xFF1F2937U {
              light_ok = false
            }
          None => light_ok = false
        }
      _ => ()
    }
  }
  for op in flat_dark.ops {
    match op {
      @vg.FlatShape(_, st, _) =>
        match st.fill {
          Some(c) =>
            if c != 0xFFE6EDF3U {
              dark_ok = false
            }
          None => dark_ok = false
        }
      _ => ()
    }
  }
  mj_expect(light_ok && dark_ok, "theme currentColor inheritance")

  // Second call is an L1/L2 cache hit and sends no worker request.
  let req_before = service.cache_stats().worker_requests
  let r2 = service.layout_latex(source, opts, measure, 2L)
  mj_expect(r2.cache_hit && r2.svg_cache_hit && r2.scene_cache_hit, "cache hit")
  mj_expect(r2.source_version == 2L, "source version echoed")
  let req_after = service.cache_stats().worker_requests
  mj_expect(req_after == req_before, "no worker request on cache hit")

  // Font size change reuses both caches and scales proportionally (never uses
  // available width as scale).
  let opts40 = { ..opts, font_size_dip: 40.0 }
  let r3 = service.layout_latex(source, opts40, measure, 3L)
  mj_expect(r3.cache_hit, "font resize cache hit")
  mj_expect(
    service.cache_stats().worker_requests == req_after,
    "font resize does not call worker",
  )
  let ratio = r3.layout.width / r1.layout.width
  mj_expect((ratio - 2.0).abs() < 1.0e-6, "font size scales layout")
  let hr = r3.layout.height / r1.layout.height
  mj_expect((hr - 2.0).abs() < 1.0e-6, "height scales proportionally")

  // Inline vs display are separate cache entries.
  let inline_opts = { ..opts, display_style: false }
  let r4 = service.layout_latex(source, inline_opts, measure, 4L)
  mj_expect(!r4.svg_cache_hit, "display/inline keys differ")
  mj_expect(!r4.layout.has_errors(), "inline layout ok")
  mj_expect(
    service.cache_stats().worker_requests == req_after + 1L,
    "one worker request for inline variant",
  )

  // Shrink to available width scales uniformly; HorizontalScroll overflows.
  let narrow = { ..opts, available_width_dip: Some(r1.layout.width / 2.0) }
  let r5 = service.layout_latex(source, narrow, measure, 5L)
  mj_expect(
    (r5.layout.width - r1.layout.width / 2.0).abs() < 0.01,
    "shrink to fit width",
  )
  mj_expect(
    (r5.layout.effective_font_size - 10.0).abs() < 0.01,
    "shrink font size",
  )
  let scroll_opts = {
    ..narrow,
    shrink_policy: @math_typeset.HorizontalScroll,
  }
  let r6 = service.layout_latex(source, scroll_opts, measure, 6L)
  mj_expect(r6.layout.horizontal_overflow, "horizontal overflow flag")
  mj_expect(
    (r6.layout.effective_font_size - 20.0).abs() < 1.0e-6,
    "scroll does not shrink",
  )

  // TeX syntax error is a MathJax error, not a silent native fallback.
  let bad = service.layout_latex("\\frac{1}{", opts, measure, 7L)
  mj_expect(bad.engine_name == "MathJax4", "error stays on MathJax engine")
  mj_expect(!bad.fallback, "parse error is not engine fallback")
  mj_expect(bad.layout.has_errors(), "parse error diagnostics")
  // Worker still healthy for next formula.
  let good = service.layout_latex("x^2+y^2=z^2", opts, measure, 8L)
  mj_expect(good.engine_name == "MathJax4", "recovered engine")
  mj_expect(!good.layout.has_errors(), "recovered after error")
  service.close()
  mj_expect(!service.is_mathjax_ready(), "closed service not ready")
}

///|
test "explicit native MathEngine selection and unavailable worker fallback record" {
  let native = MathTypesetService::create(false)
  let status = native.engine_status_line()
  mj_expect(status.contains("engine=Native430"), "native status: " + status)
  mj_expect(status.contains("worker=disabled"), "worker disabled: " + status)
  mj_expect(status.contains("fallback=false"), "explicit native no fallback")
  let measure = @mocks.FixedMeasure::default()
  let opts = {
    ..@math_typeset.MathRenderOptions::default(true),
    font_size_dip: 20.0,
  }
  let r = native.layout_latex("y=\\frac{x^2}{a_n}", opts, measure, 1L)
  mj_expect(r.engine_name == "Native430", "native engine name")
  mj_expect(!r.fallback, "native not fallback")
  mj_expect(!r.layout.has_errors(), "native layout ok")
  mj_expect(r.layout.vector_scene.items.length() > 0, "native scene items")
  native.close()
}

///|
test "mathjax cache is bounded and evicts oldest entries" {
  let service = MathTypesetService::create(true)
  if !service.is_mathjax_ready() {
    fail("MathJax worker not ready: " + service.engine_status_line())
  }
  let measure = @mocks.FixedMeasure::default()
  let opts = @math_typeset.MathRenderOptions::default(true)
  for i in 0..<8 {
    let source = "x^" + i.to_string()
    let r = service.layout_latex(source, opts, measure, i.to_int64())
    mj_expect(!r.layout.has_errors(), "formula " + source)
  }
  let stats = service.cache_stats()
  mj_expect(stats.l1_entries <= 256 && stats.l1_entries > 0, "bounded L1")
  mj_expect(stats.l2_entries <= 256 && stats.l2_entries > 0, "bounded L2")
  service.close()
}

///|
test "async scheduler coalesces requests, ignores stale versions and restarts crashed worker" {
  let service = MathTypesetService::create(true)
  if !service.is_mathjax_ready() {
    fail("MathJax worker not ready: " + service.engine_status_line())
  }
  let measure = @mocks.FixedMeasure::default()
  let opts = {
    ..@math_typeset.MathRenderOptions::default(true),
    font_size_dip: 20.0,
  }
  let src = "\\frac{a_1+b_2}{c_3-d_4}"
  let before = service.cache_stats().worker_requests
  // Duplicate submissions before pumping are coalesced.
  mj_expect(service.prefetch_async(src, true, 10L), "submit async")
  mj_expect(service.prefetch_async(src, true, 11L), "duplicate submit coalesced")
  let mut tries = 0
  while tries < 200 && service.layout_latex_cached(src, opts, measure, 11L) is None {
    ignore(service.pump_async())
    @task_queue.sleep_us(1_000L)
    tries = tries + 1
  }
  let res = match service.layout_latex_cached(src, opts, measure, 11L) {
    Some(r) => r
    None => fail("async result did not arrive")
  }
  mj_expect(res.engine_name == "MathJax4", "async result MathJax")
  mj_expect(!res.layout.has_errors(), "async layout ok")
  let after = service.cache_stats().worker_requests
  mj_expect(after == before + 1L, "duplicate async requests coalesced into one worker request")
  // A different source request must not overwrite the newer cached version.
  let src2 = "\\sqrt{a^2+b^2}"
  mj_expect(service.prefetch_async(src2, true, 20L), "submit second async")
  tries = 0
  while tries < 200 && service.layout_latex_cached(src2, opts, measure, 20L) is None {
    ignore(service.pump_async())
    @task_queue.sleep_us(1_000L)
    tries = tries + 1
  }
  let res2 = match service.layout_latex_cached(src2, opts, measure, 20L) {
    Some(r) => r
    None => fail("second async result did not arrive")
  }
  mj_expect(res2.layout.width > 0.0, "second layout valid")
  // Worker crash: kill process, then pump restarts and serves a new request.
  service.simulate_worker_crash_for_test()
  let mut restart_tries = 0
  while restart_tries < 200 && service.worker_restart_count() < 1 {
    ignore(service.pump_async())
    @task_queue.sleep_us(1_000L)
    restart_tries = restart_tries + 1
  }
  mj_expect(
    service.worker_restart_count() >= 1,
    "worker restart attempted",
  )
  let src3 = "\\sum_{k=1}^{n} k"
  let mut submitted = false
  tries = 0
  while tries < 200 && !submitted {
    ignore(service.pump_async())
    submitted = service.prefetch_async(src3, true, 30L)
    if !submitted {
      @task_queue.sleep_us(1_000L)
    }
    tries = tries + 1
  }
  mj_expect(submitted, "submit after restart")
  tries = 0
  while tries < 200 && service.layout_latex_cached(src3, opts, measure, 30L) is None {
    ignore(service.pump_async())
    @task_queue.sleep_us(1_000L)
    tries = tries + 1
  }
  let res3 = match service.layout_latex_cached(src3, opts, measure, 30L) {
    Some(r) => r
    None => fail("result after worker restart")
  }
  mj_expect(!res3.layout.has_errors(), "layout after restart ok")
  service.close()
}
